-- 233: modelo versionado y candidato de aplicacion atomica. Bloqueado hasta integracion.
BEGIN;
SET LOCAL lock_timeout='5s';

-- Capital contractual permanece inalterado; nuevo saldo de apertura solo para versiones prepago.
ALTER TABLE public.pag_planes_pago ADD COLUMN capital_apertura_prepago numeric(14,2);
ALTER TABLE public.pag_planes_pago ADD CONSTRAINT ck_plan_capital_apertura_prepago
 CHECK (capital_apertura_prepago IS NULL OR
 (numero_version>1 AND capital_apertura_prepago>0 AND capital_apertura_prepago<=capital_financiado
  AND monto_interes_total IS NOT NULL AND monto_total_financiado IS NOT NULL));
ALTER TABLE public.pag_planes_pago DROP CONSTRAINT chk_pag_planes_pago_total_calculado;
ALTER TABLE public.pag_planes_pago ADD CONSTRAINT chk_pag_planes_pago_total_calculado
 CHECK ((monto_interes_total IS NULL AND monto_total_financiado IS NULL) OR
 (monto_interes_total IS NOT NULL AND monto_total_financiado IS NOT NULL
 AND monto_total_financiado=coalesce(capital_apertura_prepago,capital_financiado)+monto_interes_total));

-- Catalogos reservados, inactivos hasta adaptar y probar todos los consumidores.
INSERT INTO public.cfg_tipos_aplicacion_pago(codigo,nombre,descripcion,activo,orden)
 VALUES ('AMORTIZACION_CAPITAL','Amortizacion extraordinaria de capital','Prepago de principal',false,90),
 ('INTERES_DEVENGADO','Interes devengado de prepago','Interes hasta fecha bancaria',false,91);
INSERT INTO public.cfg_estados_plan_pago(codigo,nombre,descripcion,es_final,activo,orden)
 VALUES ('SUSTITUIDO','Sustituido por prepago','Version historica, no exigible',true,false,90);
INSERT INTO public.cfg_estados_cuota(codigo,nombre,descripcion,es_final,activo,orden)
 VALUES ('SUSTITUIDA','Sustituida por prepago','Obligacion reemplazada, no exigible',true,false,90);
INSERT INTO public.fin_categorias(id_tipo_movimiento_financiero,codigo,nombre,descripcion,activo,orden)
 SELECT id_tipo_movimiento_financiero,'INGRESO_PREPAGO_VENTA','Ingreso por prepago de venta',
 'Un solo ingreso por capital e interes efectivamente recibidos',false,90
 FROM public.cfg_tipos_movimiento_financiero WHERE codigo='INGRESO';

CREATE TABLE sgi_finanzas_privado.pag_ejecuciones_prepago_v1 (
 id_solicitud uuid PRIMARY KEY REFERENCES sgi_finanzas_privado.pag_solicitudes_prepago_v1(id_solicitud),
 id_carga uuid NOT NULL UNIQUE REFERENCES sgi_finanzas_privado.pag_evidencias_prepago_v1(id_carga),
 id_pago bigint NOT NULL UNIQUE REFERENCES public.pag_pagos(id_pago),
 id_voucher bigint NOT NULL UNIQUE REFERENCES public.pag_vouchers(id_voucher),
 id_movimiento bigint NOT NULL UNIQUE REFERENCES public.fin_movimientos(id_movimiento),
 id_plan_anterior bigint NOT NULL REFERENCES public.pag_planes_pago(id_plan_pago),
 id_plan_nuevo bigint UNIQUE REFERENCES public.pag_planes_pago(id_plan_pago),
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha_efectiva date NOT NULL,
 capital_antes numeric(14,2) NOT NULL CHECK(capital_antes>0),
 capital_amortizado numeric(14,2) NOT NULL CHECK(capital_amortizado>0),
 capital_despues numeric(14,2) NOT NULL CHECK(capital_despues>=0),
 interes_devengado numeric(14,2) NOT NULL CHECK(interes_devengado>=0),
 ingreso numeric(14,2) NOT NULL CHECK(ingreso>0),
 ahorro_intereses numeric(14,2) NOT NULL CHECK(ahorro_intereses>=0),
 creado_en timestamptz NOT NULL DEFAULT now(),
 CHECK(capital_antes=capital_amortizado+capital_despues),
 CHECK(ingreso=capital_amortizado+interes_devengado),
 CHECK((capital_despues=0)=(id_plan_nuevo IS NULL)),
 CHECK(id_plan_nuevo IS NULL OR id_plan_nuevo<>id_plan_anterior)
);
CREATE INDEX ix_ejecucion_prepago_anterior_v1 ON sgi_finanzas_privado.pag_ejecuciones_prepago_v1(id_plan_anterior);
CREATE INDEX ix_ejecucion_prepago_actor_v1 ON sgi_finanzas_privado.pag_ejecuciones_prepago_v1(id_actor);
ALTER TABLE sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.pag_ejecuciones_prepago_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

-- La activacion requiere migracion posterior, no una bandera editable desde la UI.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1()
 RETURNS boolean LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$ SELECT false $$;

-- Impide crear una nueva version prepago fuera del proceso integrado mientras esta bloqueado.
CREATE FUNCTION sgi_finanzas_privado.trg_prepago_version_bloqueada_v1()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 IF NEW.capital_apertura_prepago IS NOT NULL AND NOT sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1()
 THEN RAISE EXCEPTION 'PREPAGO_EJECUCION_BLOQUEADA|Versionamiento no habilitado.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_prepago_version_bloqueada_v1 BEFORE INSERT OR UPDATE OF capital_apertura_prepago
 ON public.pag_planes_pago FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_prepago_version_bloqueada_v1();

-- Valida cronograma antes de cualquier escritura: montos, fechas y sumas exactas.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b jsonb)
 RETURNS void LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE c jsonb; saldo numeric; capital numeric; interes numeric; suma_interes numeric:=0;
 numero integer:=0; fecha date; anterior date;
BEGIN
 IF b IS NULL OR jsonb_typeof(b->'cuotas') IS DISTINCT FROM 'array'
 OR NOT (b ?& ARRAY['capitalAntes','capitalExtraordinario','capitalDespues','interesDevengado',
 'interesFuturoOriginal','interesFuturoNuevo','ahorroEstimado','montoReferencialDeposito','totalFuturo','fechaCorte','cantidadCuotas'])
 THEN RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Proyeccion incompleta.'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ARRAY['capitalAntes','capitalExtraordinario','capitalDespues','interesDevengado',
 'interesFuturoOriginal','interesFuturoNuevo','ahorroEstimado','montoReferencialDeposito','totalFuturo','cantidadCuotas']) k
 WHERE jsonb_typeof(b->k) IS DISTINCT FROM 'number' OR (b->>k)::numeric<0
 OR (b->>k)::numeric<>round((b->>k)::numeric,2))
 THEN RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Importes invalidos.'; END IF;
 saldo:=(b->>'capitalDespues')::numeric; anterior:=(b->>'fechaCorte')::date;
 IF anterior IS NULL OR NOT isfinite(anterior) OR (b->>'capitalExtraordinario')::numeric<=0
 OR (b->>'capitalAntes')::numeric<>(b->>'capitalExtraordinario')::numeric+saldo
 OR (b->>'montoReferencialDeposito')::numeric<>(b->>'capitalExtraordinario')::numeric+(b->>'interesDevengado')::numeric
 OR (b->>'interesFuturoOriginal')::numeric<>(b->>'interesFuturoNuevo')::numeric+(b->>'ahorroEstimado')::numeric
 OR (b->>'totalFuturo')::numeric<>saldo+(b->>'interesFuturoNuevo')::numeric
 OR jsonb_array_length(b->'cuotas')>36 OR jsonb_array_length(b->'cuotas')<>(b->>'cantidadCuotas')::numeric
 OR (saldo=0)<>(jsonb_array_length(b->'cuotas')=0)
 THEN RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Totales inconsistentes.'; END IF;
 FOR c IN SELECT value FROM jsonb_array_elements(b->'cuotas') LOOP
  numero:=numero+1;
  IF NOT (c ?& ARRAY['numero','capital','interes','importe','saldo','vencimiento'])
  OR EXISTS(SELECT 1 FROM unnest(ARRAY['numero','capital','interes','importe','saldo']) k
    WHERE jsonb_typeof(c->k) IS DISTINCT FROM 'number' OR (c->>k)::numeric<0
      OR (c->>k)::numeric<>round((c->>k)::numeric,2))
  THEN RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Cuota incompleta.'; END IF;
  capital:=(c->>'capital')::numeric; interes:=(c->>'interes')::numeric; fecha:=(c->>'vencimiento')::date;
  saldo:=saldo-capital; suma_interes:=suma_interes+interes;
  IF (c->>'numero')::numeric<>numero OR fecha IS NULL OR NOT isfinite(fecha) OR fecha<=anterior
    OR capital<=0 OR saldo<0 OR saldo<>(c->>'saldo')::numeric OR capital+interes<>(c->>'importe')::numeric
  THEN RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Cuota inconsistente.'; END IF;
  anterior:=fecha;
 END LOOP;
 IF saldo<>0 OR suma_interes<>(b->>'interesFuturoNuevo')::numeric
 THEN RAISE EXCEPTION 'PREPAGO_RESULTADO_INVALIDO|Saldo o interes final incorrecto.'; END IF;
END $$;

-- Candidato de ejecucion: solo primera version, misma fecha bancaria que cotizacion,
-- sin vencidos/anticipos/parciales; prevalidacion 231 recalcula la proyeccion.
-- No hay COMMIT parcial. El gate anterior es incondicionalmente falso en esta entrega.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 p public.pag_planes_pago%ROWTYPE; nuevo public.pag_planes_pago%ROWTYPE;
 ejec sgi_finanzas_privado.pag_ejecuciones_prepago_v1%ROWTYPE;
 b jsonb; control jsonb; cuota jsonb; saldo numeric; interes numeric; ahorro numeric;
 pago bigint; voucher bigint; movimiento bigint; plan_nuevo bigint;
 estado_pago integer; estado_voucher integer; estado_mov integer; estado_sust integer; estado_completo integer;
 estado_cuota_sust integer; estado_cuota_pend integer; tipo_capital integer; tipo_interes integer; categoria bigint;
 fecha_banco timestamptz; tipo_cuenta text; metodo text;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 IF NOT sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1()
 THEN RAISE EXCEPTION 'PREPAGO_EJECUCION_BLOQUEADA|Falta integracion y aprobacion de politica.'; END IF;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Evidencia no disponible.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud;
 -- Escritores legados bloquean primero el plan; revisar orden global antes de activar.
 SELECT * INTO p FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud FOR UPDATE;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga FOR UPDATE;
 SELECT * INTO ejec FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 WHERE id_solicitud=a.id_solicitud;
 IF FOUND THEN
  IF ejec.id_carga<>p_carga THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Ya existe otra ejecucion.'; END IF;
  RETURN to_jsonb(ejec)||jsonb_build_object('reutilizado',true);
 END IF;
 IF NOT p.es_vigente OR p.numero_version<>1 OR a.monto_obligaciones_previas<>0
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Plan fuera de alcance.'; END IF;
 IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(a.id_venta,NULL::bigint)
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Venta en anulacion.'; END IF;
 control:=sgi_finanzas_privado.sp_fin_prepago_prevalidar_aplicacion_v1(p_actor,p_carga);
 IF control->>'controlesPreliminaresSuperados' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Prevalidacion no superada.'; END IF;
 b:=a.simulacion; PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 saldo:=(b->>'capitalDespues')::numeric; interes:=(b->>'interesFuturoNuevo')::numeric; ahorro:=(b->>'ahorroEstimado')::numeric;
 IF (b->>'capitalAntes')::numeric<>a.capital_antes OR (b->>'capitalExtraordinario')::numeric<>a.capital_extraordinario
 OR (b->>'interesDevengado')::numeric<>a.interes_devengado OR (b->>'montoReferencialDeposito')::numeric<>e.monto_verificado
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Distribucion distinta.'; END IF;
 SELECT tc.codigo INTO STRICT tipo_cuenta FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera tc USING(id_tipo_cuenta_financiera)
 WHERE c.id_cuenta_financiera=e.id_cuenta_verificada AND c.activo AND c.permite_ingresos AND c.id_moneda=a.id_moneda FOR UPDATE OF c;
 SELECT codigo INTO STRICT metodo FROM public.cfg_metodos_pago WHERE id_metodo_pago=e.id_metodo_pago AND activo;
 IF NOT ((metodo IN ('TRANSFERENCIA','DEPOSITO') AND tipo_cuenta='BANCO') OR (metodo='YAPE_PLIN' AND tipo_cuenta='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Medio y cuenta incompatibles.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('PREPAGO-BANCO:'||e.id_cuenta_verificada||':'||e.fecha_verificada||':'||e.numero_verificado,0));
 IF EXISTS(SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago st USING(id_estado_pago)
 WHERE st.codigo<>'ANULADO' AND lower(btrim(pg.numero_operacion))=e.numero_verificado
 AND (pg.id_venta=a.id_venta OR ((pg.fecha_operacion AT TIME ZONE 'America/Lima')::date=e.fecha_verificada
 AND (pg.id_cuenta_declarada=e.id_cuenta_verificada OR EXISTS(SELECT 1 FROM public.fin_movimientos fm
 WHERE fm.id_pago=pg.id_pago AND fm.id_cuenta_financiera=e.id_cuenta_verificada)))))
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion bancaria duplicada.'; END IF;
 SELECT id_estado_pago INTO STRICT estado_pago FROM public.cfg_estados_pago WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_voucher INTO STRICT estado_voucher FROM public.cfg_estados_voucher WHERE codigo='APROBADO' AND activo;
 SELECT id_estado_movimiento_financiero INTO STRICT estado_mov FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_plan_pago INTO STRICT estado_sust FROM public.cfg_estados_plan_pago WHERE codigo='SUSTITUIDO' AND activo;
 SELECT id_estado_plan_pago INTO STRICT estado_completo FROM public.cfg_estados_plan_pago WHERE codigo='COMPLETADO' AND activo;
 SELECT id_estado_cuota INTO STRICT estado_cuota_sust FROM public.cfg_estados_cuota WHERE codigo='SUSTITUIDA' AND activo;
 SELECT id_estado_cuota INTO STRICT estado_cuota_pend FROM public.cfg_estados_cuota WHERE codigo='PENDIENTE' AND activo;
 SELECT id_tipo_aplicacion_pago INTO STRICT tipo_capital FROM public.cfg_tipos_aplicacion_pago WHERE codigo='AMORTIZACION_CAPITAL' AND activo;
 SELECT id_tipo_aplicacion_pago INTO STRICT tipo_interes FROM public.cfg_tipos_aplicacion_pago WHERE codigo='INTERES_DEVENGADO' AND activo;
 SELECT c.id_categoria INTO STRICT categoria FROM public.fin_categorias c JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 WHERE c.codigo='INGRESO_PREPAGO_VENTA' AND c.activo AND t.codigo='INGRESO';
 fecha_banco:=(e.fecha_verificada+time '12:00') AT TIME ZONE 'America/Lima';
 INSERT INTO public.pag_pagos(id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,codigo,monto,fecha_operacion,
 numero_operacion,observaciones,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion,id_cuenta_declarada)
 VALUES(a.id_venta,p.id_plan_pago,estado_pago,e.id_metodo_pago,a.id_moneda,'PRE-'||replace(a.id_solicitud::text,'-',''),
 e.monto_verificado,fecha_banco,e.numero_verificado,'Prepago conforme',a.id_actor,p_actor,now(),e.id_cuenta_verificada)
 RETURNING id_pago INTO pago;
 INSERT INTO public.pag_vouchers(id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,clave_archivo,
 tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,fecha_validacion,id_usuario_validacion,activo)
 VALUES(pago,estado_voucher,'PRE-'||replace(e.id_carga::text,'-',''),1,e.nombre_archivo,e.clave_archivo,
 e.tipo_mime,e.tamanio_bytes,e.recibido_en,e.id_actor,now(),p_actor,true) RETURNING id_voucher INTO voucher;
 INSERT INTO public.pag_aplicaciones_pago(id_pago,id_tipo_aplicacion_pago,id_plan_pago,monto_aplicado,id_usuario_aplicacion)
 VALUES(pago,tipo_capital,p.id_plan_pago,a.capital_extraordinario,p_actor);
 IF a.interes_devengado>0 THEN
 INSERT INTO public.pag_aplicaciones_pago(id_pago,id_tipo_aplicacion_pago,id_plan_pago,monto_aplicado,id_usuario_aplicacion)
 VALUES(pago,tipo_interes,p.id_plan_pago,a.interes_devengado,p_actor);
 END IF;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,
 monto,fecha_movimiento,numero_operacion,concepto,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
 VALUES(categoria,e.id_cuenta_verificada,estado_mov,pago,'FIN-PRE-'||pago,e.monto_verificado,fecha_banco,e.numero_verificado,
 'Ingreso por prepago',p_actor,p_actor,now()) RETURNING id_movimiento INTO movimiento;
 -- Solo cuotas futuras sin pagos: las pagadas se conservan.
 UPDATE public.pag_cuotas c SET id_estado_cuota=estado_cuota_sust,fecha_actualizacion=now()
 WHERE c.id_plan_pago=p.id_plan_pago AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)=c.monto_cuota;
 IF saldo>0 THEN
  UPDATE public.pag_planes_pago SET es_vigente=false,id_estado_plan_pago=estado_sust,
  fecha_cierre=now(),motivo_cierre='Sustitucion por prepago',fecha_actualizacion=now() WHERE id_plan_pago=p.id_plan_pago;
  INSERT INTO public.pag_planes_pago(id_venta,id_estado_plan_pago,id_moneda,codigo,numero_version,monto_venta,monto_inicial,
  monto_reserva_aplicada,capital_financiado,capital_apertura_prepago,tasa_interes_pct,monto_interes_total,monto_total_financiado,
  numero_cuotas,fecha_inicio,fecha_primera_cuota,es_vigente)
  VALUES(p.id_venta,p.id_estado_plan_pago,p.id_moneda,'PLP-'||replace(a.id_solicitud::text,'-',''),p.numero_version+1,
  p.monto_venta,p.monto_inicial,p.monto_reserva_aplicada,p.capital_financiado,saldo,p.tasa_interes_pct,interes,saldo+interes,
  jsonb_array_length(b->'cuotas'),e.fecha_verificada,(b->'cuotas'->0->>'vencimiento')::date,true) RETURNING * INTO nuevo;
  IF nuevo.politica_financiera_snapshot IS DISTINCT FROM p.politica_financiera_snapshot
  THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Snapshot heredado distinto.'; END IF;
  plan_nuevo:=nuevo.id_plan_pago;
  FOR cuota IN SELECT value FROM jsonb_array_elements(b->'cuotas') LOOP
   INSERT INTO public.pag_cuotas(id_plan_pago,id_estado_cuota,numero_cuota,fecha_vencimiento,monto_capital,monto_interes,monto_cuota)
   VALUES(plan_nuevo,estado_cuota_pend,(cuota->>'numero')::integer,(cuota->>'vencimiento')::date,
   (cuota->>'capital')::numeric,(cuota->>'interes')::numeric,(cuota->>'importe')::numeric);
  END LOOP;
  INSERT INTO sgi_finanzas_privado.pag_versiones_prepago_v1(id_plan_nuevo,id_plan_anterior,id_venta,id_moneda,id_solicitud,
  capital_apertura,interes_futuro,fecha_efectiva) VALUES(plan_nuevo,p.id_plan_pago,p.id_venta,p.id_moneda,a.id_solicitud,saldo,interes,e.fecha_verificada);
  INSERT INTO public.pag_planes_pago_historial_estado(id_plan_pago,id_estado_anterior,id_estado_nuevo,motivo,id_usuario_cambio)
  VALUES(p.id_plan_pago,p.id_estado_plan_pago,estado_sust,'Sustitucion por prepago',p_actor),
  (plan_nuevo,NULL,p.id_estado_plan_pago,'Nueva version por prepago',p_actor);
 ELSE
  -- Liquidacion: no insertar plan ni cuotas de importe cero.
  UPDATE public.pag_planes_pago SET id_estado_plan_pago=estado_completo,fecha_actualizacion=now() WHERE id_plan_pago=p.id_plan_pago;
  INSERT INTO public.pag_planes_pago_historial_estado(id_plan_pago,id_estado_anterior,id_estado_nuevo,motivo,id_usuario_cambio)
  VALUES(p.id_plan_pago,p.id_estado_plan_pago,estado_completo,'Liquidacion anticipada',p_actor);
 END IF;
 INSERT INTO sgi_finanzas_privado.pag_ejecuciones_prepago_v1(id_solicitud,id_carga,id_pago,id_voucher,id_movimiento,id_plan_anterior,
 id_plan_nuevo,id_actor,fecha_efectiva,capital_antes,capital_amortizado,capital_despues,interes_devengado,ingreso,ahorro_intereses)
 VALUES(a.id_solicitud,p_carga,pago,voucher,movimiento,p.id_plan_pago,plan_nuevo,p_actor,e.fecha_verificada,a.capital_antes,
 a.capital_extraordinario,saldo,a.interes_devengado,e.monto_verificado,ahorro) RETURNING * INTO ejec;
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='APLICADA',id_pago=pago,actualizado_en=now() WHERE id_solicitud=a.id_solicitud;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),a.id_solicitud,p_actor,'APLICACION',to_jsonb(ejec));
 RETURN to_jsonb(ejec)||jsonb_build_object('reutilizado',false);
END $$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1(),
 sgi_finanzas_privado.trg_prepago_version_bloqueada_v1(),
 sgi_finanzas_privado.fn_prepago_validar_resultado_v1(jsonb),
 sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(bigint,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
