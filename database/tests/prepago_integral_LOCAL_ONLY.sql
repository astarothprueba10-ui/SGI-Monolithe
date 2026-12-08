\set ON_ERROR_STOP on
-- ONLY: disposable database monolithe_prepago_test. Never use on shared Supabase.
-- All data and DDL inside this transaction are rolled back.
BEGIN;
DO $$
BEGIN
 IF current_database()<>'monolithe_prepago_test' THEN
  RAISE EXCEPTION 'Ejecutar solamente en base desechable monolithe_prepago_test.';
 END IF;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() OR sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1()
 THEN RAISE EXCEPTION 'Se esperaba bloqueo inicial.'; END IF;
END $$;

CREATE TEMP TABLE prepago_fixture (
 actor bigint, revisor bigint, carga1 uuid, carga2 uuid, solicitud2 uuid,
 operacion2 text, modalidad2 text, abono2 numeric, bytes2 bigint
) ON COMMIT DROP;
INSERT INTO prepago_fixture VALUES (
 :'actor'::bigint, :'revisor'::bigint, :'carga1'::uuid, :'carga2'::uuid,
 :'solicitud2'::uuid, :'operacion2', :'modalidad2', nullif(:'abono2','')::numeric, :'bytes2'::bigint
);
DO $$
DECLARE f prepago_fixture%ROWTYPE; e record; a record;
BEGIN
 SELECT * INTO STRICT f FROM prepago_fixture;
 IF f.actor=f.revisor THEN RAISE EXCEPTION 'Revisores deben ser distintos'; END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(f.actor,true);
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(f.revisor,true);
 PERFORM sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 SELECT * INTO STRICT e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=f.carga1;
 SELECT * INTO STRICT a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud;
 IF e.estado<>'VERIFICADA' OR a.estado<>'CONFORME' OR a.simulacion->>'metodo' IS DISTINCT FROM 'PRORRATA_DIAS_PERIODO_V2'
 OR a.id_pago IS NOT NULL OR a.fecha_corte<>(now() AT TIME ZONE 'America/Lima')::date
 OR NOT sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e)
 THEN RAISE EXCEPTION 'Se requiere fixture sintetico cotizado, conforme y con voucher real verificado.'; END IF;
END $$;

-- These overrides are test-only, transaction-local and never committed.
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1()
RETURNS boolean LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$ SELECT true $$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1()
RETURNS boolean LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$ SELECT true $$;
UPDATE public.cfg_tipos_aplicacion_pago SET activo=true WHERE codigo IN ('AMORTIZACION_CAPITAL','INTERES_DEVENGADO');
UPDATE public.cfg_estados_plan_pago SET activo=true WHERE codigo='SUSTITUIDO';
UPDATE public.cfg_estados_cuota SET activo=true WHERE codigo='SUSTITUIDA';
UPDATE public.fin_categorias SET activo=true WHERE codigo='INGRESO_PREPAGO_VENTA';

-- A failure at the execution audit insert must roll back prior payment, movement and plan writes.
CREATE FUNCTION pg_temp.prepago_fallo_inyectado() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION USING ERRCODE='ZX002', MESSAGE='Fallo de prueba despues de escrituras'; END $$;
CREATE TRIGGER prepago_fallo_inyectado BEFORE INSERT ON sgi_finanzas_privado.pag_ejecuciones_prepago_v1
FOR EACH ROW EXECUTE FUNCTION pg_temp.prepago_fallo_inyectado();
DO $$
DECLARE f prepago_fixture%ROWTYPE; a record; base jsonb; p bigint; q bigint; s bigint;
BEGIN
 SELECT * INTO STRICT f FROM prepago_fixture;
 SELECT a0.id_venta,a0.id_solicitud INTO STRICT a
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a0 JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud)
 WHERE e.id_carga=f.carga1;
 base:=sgi_finanzas_privado.fn_prepago_estado_financiero_v1(a.id_venta,NULL);
 SELECT count(*) INTO p FROM public.pag_planes_pago WHERE id_venta=a.id_venta;
 SELECT count(*) INTO q FROM public.pag_cuotas c JOIN public.pag_planes_pago pp USING(id_plan_pago) WHERE pp.id_venta=a.id_venta;
 BEGIN
  PERFORM sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(f.actor,f.carga1);
  RAISE EXCEPTION 'No se inyecto el fallo';
 EXCEPTION WHEN SQLSTATE 'ZX002' THEN NULL; END;
 IF base IS DISTINCT FROM sgi_finanzas_privado.fn_prepago_estado_financiero_v1(a.id_venta,NULL)
 OR p<>(SELECT count(*) FROM public.pag_planes_pago WHERE id_venta=a.id_venta)
 OR q<>(SELECT count(*) FROM public.pag_cuotas c JOIN public.pag_planes_pago pp USING(id_plan_pago) WHERE pp.id_venta=a.id_venta)
 OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 WHERE id_solicitud=a.id_solicitud)
 OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1 WHERE id_solicitud=a.id_solicitud)
 THEN RAISE EXCEPTION 'Rollback incompleto'; END IF;
END $$;
DROP TRIGGER prepago_fallo_inyectado ON sgi_finanzas_privado.pag_ejecuciones_prepago_v1;

DO $$
DECLARE f prepago_fixture%ROWTYPE; e record; a record; r jsonb; r2 jsonb; c jsonb;
 idp bigint; idp2 bigint; importe2 numeric; op uuid:=gen_random_uuid(); antes_ingresos bigint;
BEGIN
 SELECT * INTO STRICT f FROM prepago_fixture;
 SELECT * INTO STRICT e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=f.carga1;
 SELECT * INTO STRICT a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud;
 r:=sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(f.actor,f.carga1);
 r2:=sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(f.actor,f.carga1);
 idp:=(r->>'id_pago')::bigint;
 IF r2->>'reutilizado' IS DISTINCT FROM 'true' OR r2->>'id_pago' IS DISTINCT FROM r->>'id_pago'
 OR (SELECT count(*) FROM public.fin_movimientos WHERE id_pago=idp)<>1
 OR (SELECT coalesce(sum(monto_aplicado),0) FROM public.pag_aplicaciones_pago WHERE id_pago=idp AND activo)
    IS DISTINCT FROM (r->>'ingreso')::numeric
 THEN RAISE EXCEPTION 'Pago, movimiento o idempotencia inconsistente'; END IF;

 IF r->>'id_plan_nuevo' IS NOT NULL THEN
  -- The second PDF must already have been uploaded via the LOCAL Storage API at the
  -- expected UUID path. The script will not insert fake storage.objects records.
  c:=sgi_finanzas_privado.sp_portal_prepago_cotizar_v1(a.id_actor,f.solicitud2,a.id_venta,f.modalidad2,f.abono2);
  importe2:=(c->>'montoCotizado')::numeric;
  PERFORM sgi_finanzas_privado.sp_portal_prepago_conformar_v1(a.id_actor,f.solicitud2,importe2);
  PERFORM sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(a.id_actor,f.solicitud2,f.carga2,
    e.id_metodo_pago,a.fecha_corte,f.operacion2,importe2,'segundo.pdf','application/pdf',f.bytes2);
  PERFORM sgi_finanzas_privado.sp_portal_prepago_registrar_evidencia_v1(a.id_actor,f.carga2);
  PERFORM sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(f.actor,f.carga2,'VERIFICADA',NULL,
    e.id_cuenta_verificada,a.fecha_corte,f.operacion2,importe2);
  r2:=sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(f.actor,f.carga2);
  idp2:=(r2->>'id_pago')::bigint;
  IF r2->>'id_plan_anterior' IS DISTINCT FROM r->>'id_plan_nuevo'
  OR (r2->>'capital_antes')::numeric IS DISTINCT FROM (r->>'capital_despues')::numeric
  OR (SELECT count(*) FROM public.fin_movimientos WHERE id_pago=idp2)<>1
  THEN RAISE EXCEPTION 'Cadena de ejecucion inconsistente'; END IF;
  BEGIN
   PERFORM sgi_finanzas_privado.sp_fin_prepago_rectificar_imputacion_v1(f.revisor,a.id_solicitud,gen_random_uuid(),
     'Rectificacion sintetica antigua','fixture-test');
   RAISE EXCEPTION 'Rectificacion antigua admitida';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_REVISION_OBLIGATORIA|%' THEN RAISE; END IF; END;
 ELSE
  IF (r->>'capital_despues')::numeric<>0 THEN RAISE EXCEPTION 'Liquidacion incorrecta'; END IF;
  idp2:=idp;
  f.solicitud2:=a.id_solicitud;
 END IF;

 SELECT count(*) INTO antes_ingresos FROM public.fin_movimientos WHERE id_pago=idp2;
 c:=sgi_finanzas_privado.sp_fin_prepago_rectificar_imputacion_v1(f.revisor,f.solicitud2,op,
   'Rectificacion sintetica de prueba','fixture-test');
 IF c->>'ingresoConservado' IS DISTINCT FROM 'true' OR c->>'devolucion' IS DISTINCT FROM 'false'
 OR EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago WHERE id_pago=idp2 AND activo)
 OR antes_ingresos<>(SELECT count(*) FROM public.fin_movimientos WHERE id_pago=idp2)
 OR NOT EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago)
 WHERE p.id_pago=idp2 AND ep.codigo='CONFIRMADO')
 OR (SELECT count(*) FROM public.pag_planes_pago WHERE id_venta=a.id_venta AND es_vigente)<>1
 THEN RAISE EXCEPTION 'Rectificacion inconsistente'; END IF;
 c:=sgi_finanzas_privado.sp_fin_prepago_rectificar_imputacion_v1(f.revisor,f.solicitud2,op,
   'Rectificacion sintetica de prueba','fixture-test');
 IF c->>'reutilizado' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Reintento de rectificacion incorrecto'; END IF;
END $$;
SELECT 'Prueba integral local superada; se revierten todos los cambios' AS resultado;
ROLLBACK;
