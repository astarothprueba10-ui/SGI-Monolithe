-- Prueba de cotización/conformidad sin persistencia; ejecutar con psql.
-- Variables: actor, venta, plan, cantidad, monto. No sube archivos ni aplica dinero.
\set ON_ERROR_STOP on
BEGIN;
CREATE TEMP TABLE prepago_smoke_args(actor bigint,venta bigint,plan bigint,cantidad integer,monto numeric) ON COMMIT DROP;
INSERT INTO prepago_smoke_args VALUES(:'actor'::bigint,:'venta'::bigint,:'plan'::bigint,:'cantidad'::integer,:'monto'::numeric);
DO $$
DECLARE f prepago_smoke_args%ROWTYPE; modo text; r jsonb; c jsonb; s uuid; importe numeric; antes bigint;
BEGIN
 SELECT * INTO STRICT f FROM prepago_smoke_args;
 IF NOT sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() THEN RAISE EXCEPTION 'Flujo deshabilitado'; END IF;
 SELECT count(*) INTO antes FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1;
 FOREACH modo IN ARRAY ARRAY['REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL'] LOOP
  BEGIN
   s:=gen_random_uuid();
   r:=sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(f.actor,f.venta,modo,CASE WHEN modo='LIQUIDACION_TOTAL' THEN NULL ELSE f.monto END);
   importe:=(r->>'montoReferencialDeposito')::numeric;
   IF coalesce((r->>'soloEstimacion')::boolean,false) OR (r->>'fechaCorte')::date IS DISTINCT FROM (now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'Proyeccion no operativa'; END IF;
   c:=sgi_finanzas_privado.sp_portal_prepago_flujo_cotizar_v1(f.actor,s,f.venta,f.plan,modo,CASE WHEN modo='LIQUIDACION_TOTAL' THEN NULL ELSE f.cantidad END,importe,(r->>'fechaCorte')::date);
   IF c->>'estado' IS DISTINCT FROM 'SIMULADA' OR (c->>'montoCotizado')::numeric IS DISTINCT FROM importe THEN RAISE EXCEPTION 'Cotizacion inconsistente'; END IF;
   c:=sgi_finanzas_privado.sp_portal_prepago_flujo_conformar_v1(f.actor,s,importe);
   IF c->>'estado' IS DISTINCT FROM 'CONFORME' THEN RAISE EXCEPTION 'Conformidad inconsistente'; END IF;
   RAISE EXCEPTION USING ERRCODE='ZX001',MESSAGE='Prueba superada; revertir';
  EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL;
  END;
 END LOOP;
 IF antes<>(SELECT count(*) FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1) THEN RAISE EXCEPTION 'Prueba dejo solicitudes'; END IF;
END $$;
ROLLBACK;
