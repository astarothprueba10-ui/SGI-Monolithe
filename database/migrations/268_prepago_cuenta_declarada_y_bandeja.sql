-- Controles y lecturas de amortizacion. Conserva el motor y los registros históricos.
BEGIN;
ALTER TABLE sgi_finanzas_privado.pag_evidencias_prepago_v1 ADD COLUMN IF NOT EXISTS id_cuenta_declarada bigint REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera);
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(p_actor bigint, p_solicitud uuid, p_carga uuid, p_metodo integer, p_fecha date, p_numero text, p_monto numeric, p_nombre text, p_mime text, p_bytes bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 ext text; lote bigint; v_version integer; v_numero text:=lower(btrim(p_numero));
BEGIN
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,p_solicitud);
 IF p_monto IS DISTINCT FROM a.monto_declarado THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|El importe debe coincidir exactamente con la cotizacion.'; END IF;
 ext:=sgi_finanzas_privado.fn_prepago_extension_v1(p_nombre,p_mime,p_bytes);
 IF p_carga IS NULL OR p_fecha IS NULL OR NOT isfinite(p_fecha)
  OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date OR p_fecha<(now() AT TIME ZONE 'America/Lima')::date-365
  OR p_monto IS NULL OR p_monto<=0 OR p_monto>=1000000000000 OR p_monto<>round(p_monto,2)
  OR p_monto::text IN ('NaN','Infinity','-Infinity') OR v_numero IS NULL OR length(v_numero) NOT BETWEEN 1 AND 100
  OR NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE id_metodo_pago=p_metodo
    AND activo AND requiere_voucher AND requiere_numero_operacion)
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Datos bancarios invalidos.'; END IF;
 SELECT id_lote INTO lote FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE NOWAIT;
 PERFORM 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud FOR UPDATE;
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,p_solicitud);
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET estado='EXPIRADA'
 WHERE id_solicitud=p_solicitud AND estado='PREPARADA' AND expira_en<=now();
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF FOUND THEN
   IF e.id_actor<>p_actor OR e.id_solicitud<>p_solicitud OR e.estado<>'PREPARADA'
      OR e.id_metodo_pago<>p_metodo OR e.fecha_declarada<>p_fecha OR e.numero_declarado<>v_numero
      OR e.monto_declarado<>p_monto OR e.nombre_archivo<>btrim(p_nombre)
      OR e.tipo_mime<>p_mime OR e.tamanio_bytes<>p_bytes
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga no disponible.'; END IF;
 ELSE
   IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1
      WHERE id_solicitud=p_solicitud AND estado IN ('PREPARADA','RECIBIDA','VERIFICADA'))
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Existe una evidencia activa.'; END IF;
   SELECT coalesce(max(numero_version),0)+1 INTO v_version FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_solicitud=p_solicitud;
   INSERT INTO sgi_finanzas_privado.pag_evidencias_prepago_v1
   (id_carga,id_solicitud,id_actor,numero_version,id_metodo_pago,fecha_declarada,numero_declarado,monto_declarado,
    nombre_archivo,tipo_mime,tamanio_bytes,clave_archivo,expira_en)
   VALUES(p_carga,p_solicitud,p_actor,v_version,p_metodo,p_fecha,v_numero,p_monto,btrim(p_nombre),p_mime,p_bytes,
    'ventas/p-'||a.id_venta||'/l-'||lote||'/'||p_carga::text||'.'||ext,now()+interval '30 minutes')
   RETURNING * INTO e;
 END IF;
 RETURN jsonb_build_object('idCarga',e.id_carga,'bucket','vouchers-ventas-private','claveArchivo',e.clave_archivo,
   'tipoMime',e.tipo_mime,'maxBytes',5242880,'expiresInSeconds',greatest(0,floor(extract(epoch FROM e.expira_en-now()))::integer),
   'destino','PREPAGO','pagoRegistrado',false);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga duplicada.';
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_preparar_cuenta_v1(p_actor bigint,p_solicitud uuid,p_carga uuid,p_metodo integer,p_fecha date,p_numero text,p_monto numeric,p_nombre text,p_mime text,p_bytes bigint,p_cuenta bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $function$
DECLARE a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE; e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE; r jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,p_solicitud);
 IF p_cuenta IS NULL OR p_monto IS DISTINCT FROM a.monto_declarado OR NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE id_metodo_pago=p_metodo AND activo AND codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN')) THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Seleccione la cuenta e importe exacto de la cotizacion.'; END IF;
 PERFORM sgi_finanzas_privado.fn_portal_cuenta_receptora_validar_v1(p_cuenta,a.id_moneda,p_metodo);
 r:=sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(p_actor,p_solicitud,p_carga,p_metodo,p_fecha,p_numero,p_monto,p_nombre,p_mime,p_bytes);
 SELECT * INTO STRICT e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga AND id_actor=p_actor FOR UPDATE;
 IF e.id_cuenta_declarada IS NOT NULL AND e.id_cuenta_declarada IS DISTINCT FROM p_cuenta THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|La cuenta de la evidencia preparada no puede modificarse.'; END IF;
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET id_cuenta_declarada=p_cuenta WHERE id_carga=p_carga AND id_cuenta_declarada IS NULL;
 RETURN r;
END $function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_preparar_cuenta_v1(bigint,uuid,uuid,integer,date,text,numeric,text,text,bigint,bigint) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_preparar_cuenta_v1(bigint,uuid,uuid,integer,date,text,numeric,text,text,bigint,bigint) TO sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_flujo_revisar_v1(p_actor bigint, p_carga uuid, p_decision text, p_mensaje text, p_cuenta bigint, p_fecha date, p_numero text, p_monto numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r jsonb; a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE; e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 IF p_decision IS NULL OR p_decision NOT IN ('APROBAR','OBSERVAR','RECHAZAR')
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Decision invalida.'; END IF;
 SELECT z.* INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_carga=p_carga;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Evidencia no disponible.'; END IF;
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_solicitud=e.id_solicitud;
 -- El orden del aplicador se conserva; probar concurrencia con los cobros legados antes de activar.
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE NOWAIT;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE NOWAIT;
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_solicitud=e.id_solicitud FOR UPDATE;
 SELECT z.* INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_carga=p_carga FOR UPDATE;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud AND z.numero_version>e.numero_version AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')) THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Existe una evidencia posterior.'; END IF;
 IF p_decision='APROBAR' THEN
  IF a.estado='REVERTIDA' THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion rectificada.'; END IF;
  IF a.estado='APLICADA' THEN
   IF e.id_revisor IS DISTINCT FROM p_actor OR e.id_cuenta_verificada IS DISTINCT FROM p_cuenta OR e.fecha_verificada IS DISTINCT FROM p_fecha
   OR e.numero_verificado IS DISTINCT FROM lower(btrim(p_numero)) OR e.monto_verificado IS DISTINCT FROM p_monto
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|La aprobacion ya fue registrada.'; END IF;
   RETURN sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(p_actor,p_carga);
  END IF;
  IF e.id_cuenta_declarada IS NULL OR p_cuenta IS DISTINCT FROM e.id_cuenta_declarada
     OR p_fecha IS DISTINCT FROM e.fecha_declarada OR lower(btrim(p_numero)) IS DISTINCT FROM e.numero_declarado
     OR p_monto IS DISTINCT FROM e.monto_declarado OR p_monto IS DISTINCT FROM a.monto_declarado
  THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Los datos bancarios no coinciden con lo declarado. Solicite subsanacion.'; END IF;
  PERFORM sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(p_actor,p_carga,'VERIFICADA',p_mensaje,p_cuenta,p_fecha,p_numero,p_monto);
  RETURN sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(p_actor,p_carga);
 END IF;
 r:=sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(p_actor,p_carga,
 CASE WHEN p_decision='OBSERVAR' THEN 'OBSERVADA' ELSE 'RECHAZADA' END,p_mensaje,NULL,NULL,NULL,NULL);
 IF a.estado IN ('CONFORME','EN_REVISION','OBSERVADA') AND a.estado IS DISTINCT FROM r->>'estado' THEN
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado=r->>'estado',actualizado_en=now() WHERE id_solicitud=a.id_solicitud;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),a.id_solicitud,p_actor,CASE WHEN p_decision='OBSERVAR' THEN 'OBSERVACION' ELSE 'RECHAZO' END,jsonb_build_object('idCarga',p_carga,'mensaje',p_mensaje));
 END IF;
 RETURN r;
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Otra operación financiera está en curso. Vuelve a intentar.';
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_estado_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE items jsonb; metodos jsonb; motivos jsonb:='[]'::jsonb; plan record; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p_venta);
 SELECT coalesce(jsonb_agg(t.item ORDER BY t.creado_en DESC,t.id_solicitud),'[]'::jsonb) INTO items FROM (
 SELECT a.id_solicitud,a.creado_en,sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a)||
 jsonb_build_object('evidencia',CASE WHEN e.id_carga IS NULL THEN NULL ELSE
 sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e)||jsonb_build_object('idMetodoPago',e.id_metodo_pago,'nombreArchivo',e.nombre_archivo,'numeroOperacion',e.numero_declarado,'expiraEn',e.expira_en,'idCuenta',e.id_cuenta_declarada,'fechaRecepcion',e.recibido_en) END,
 'aplicada',x.id_solicitud IS NOT NULL AND r.id_solicitud IS NULL,'rectificada',r.id_solicitud IS NOT NULL,'idVoucher',x.id_voucher,'idPago',x.id_pago) item
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a
 LEFT JOIN LATERAL (SELECT z.id_carga FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud ORDER BY z.numero_version DESC LIMIT 1) ult ON true
 LEFT JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e ON e.id_carga=ult.id_carga
 LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
 LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 r ON r.id_solicitud=a.id_solicitud
 WHERE a.id_actor=p_actor AND a.id_venta=p_venta ORDER BY a.creado_en DESC,a.id_solicitud LIMIT 20
 ) t;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idMetodoPago',m.id_metodo_pago,'nombre',m.nombre,'codigo',m.codigo) ORDER BY m.orden,m.id_metodo_pago),'[]'::jsonb)
 INTO metodos FROM public.cfg_metodos_pago m WHERE m.activo AND m.requiere_voucher AND m.requiere_numero_operacion
 AND m.codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN');
 SELECT pp.id_plan_pago,pp.politica_financiera_snapshot INTO plan FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago) WHERE pp.id_venta=p_venta AND pp.es_vigente AND ep.codigo='ACTIVO';
 IF NOT FOUND THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','SIN_PLAN_ACTIVO','mensaje','No hay un financiamiento activo para esta operación.'));
 ELSE
  IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE p.id_venta=p_venta AND p.id_plan_pago IS NOT NULL AND e.codigo='REGISTRADO') THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','PAGOS_EN_REVISION','mensaje','Hay pagos pendientes de revisión. Espera su validación antes de continuar.'));
  END IF;
  IF plan.politica_financiera_snapshot IS NULL AND sgi_finanzas_privado.fn_prepago_snapshot_operativo_v1(plan.id_plan_pago) IS NULL THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','CONTRATO_NO_VERIFICADO','mensaje','El cronograma o las condiciones registradas requieren conciliación interna.'));
  END IF;
  IF EXISTS(SELECT 1 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=plan.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA') AND c.fecha_vencimiento>hoy AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)=0
    AND EXISTS(SELECT 1 FROM public.pag_cuotas anterior JOIN public.cfg_estados_cuota ea USING(id_estado_cuota)
      WHERE anterior.id_plan_pago=c.id_plan_pago AND anterior.numero_cuota<c.numero_cuota AND ea.codigo NOT IN ('ANULADA','SUSTITUIDA') AND public.fn_fin_saldo_cuota_confirmado_v1(anterior.id_cuota)>0)) THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','ANTICIPOS_POR_CONCILIAR','mensaje','Existen cuotas confirmadas fuera de orden. Deben conciliarse antes de continuar.'));
  END IF;
  IF EXISTS(SELECT 1 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=plan.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA') AND c.fecha_vencimiento<=hoy AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0) THEN
   motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','CUOTAS_EXIGIBLES','mensaje','Existen cuotas exigibles pendientes que deben conciliarse antes de continuar.'));
  END IF;
 END IF;
 IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(p_venta,NULL::bigint) THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','VENTA_EN_ANULACION','mensaje','La venta se encuentra en proceso de anulación.'));
 END IF;
 IF NOT sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() THEN
  motivos:=motivos||jsonb_build_array(jsonb_build_object('codigo','POLITICA_NO_ACTIVA','mensaje','La ejecución de pagos extraordinarios no está habilitada.'));
 END IF;
 RETURN jsonb_build_object('habilitado',sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() AND jsonb_array_length(motivos)=0,'motivoBloqueo',motivos->0->>'mensaje','motivosBloqueo',motivos,'items',items,'metodos',metodos);
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE resultado jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 WITH base AS (
 SELECT a.id_solicitud,e.recibido_en,
  CASE WHEN r.id_solicitud IS NOT NULL THEN 'RECTIFICADA'
       WHEN x.id_solicitud IS NOT NULL THEN 'APLICADA' ELSE e.estado END estado,
  jsonb_build_object('idSolicitud',a.id_solicitud,'idCarga',e.id_carga,'codigoVenta',v.codigo,'codigoSolicitud',sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(a.numero_publico,a.creado_en),'codigoPago',pg.codigo,'proyecto',pr.nombre,'lote',l.codigo,'cliente',tit.nombre,'metodo',mp.nombre,'idCuentaDeclarada',e.id_cuenta_declarada,'cuentaReceptora',coalesce(cd.nombre,cv.nombre),
   'modalidad',a.modalidad,'fechaDeclarada',e.fecha_declarada,'fechaVerificada',e.fecha_verificada,
   'fechaRecepcion',e.recibido_en,'montoDeclarado',e.monto_declarado,'montoVerificado',e.monto_verificado,
   'montoCotizado',a.monto_declarado,'capitalAntes',a.capital_antes,'capitalExtraordinario',a.capital_extraordinario,
   'capitalDespues',a.simulacion->'capitalDespues','interesDevengado',a.interes_devengado,
   'ahorroEstimado',a.simulacion->'ahorroEstimado','versionEvidencia',e.numero_version,'versionPlan',pp.numero_version,
   'codigoMetodo',mp.codigo,'nombreArchivo',e.nombre_archivo,'numeroOperacion',e.numero_declarado,'mensaje',e.mensaje,
   'planVigente',pp.es_vigente,'ingresoAplicado',x.ingreso,'idPago',x.id_pago) item
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
 JOIN public.inm_lotes l ON l.id_lote=v.id_lote
 JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 LEFT JOIN LATERAL (SELECT concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) JOIN public.core_personas p USING(id_persona) WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) tit ON true
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_origen
 JOIN LATERAL (
  SELECT z.id_carga,z.estado,z.recibido_en,z.fecha_declarada,z.fecha_verificada,z.monto_declarado,
         z.monto_verificado,z.id_cuenta_declarada,z.id_cuenta_verificada,z.id_metodo_pago,z.numero_version,z.nombre_archivo,z.numero_declarado,z.mensaje
  FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud
  AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA') ORDER BY z.numero_version DESC LIMIT 1
 ) e ON true
 JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=e.id_metodo_pago
 LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
 LEFT JOIN public.fin_cuentas_financieras cd ON cd.id_cuenta_financiera=e.id_cuenta_declarada
 LEFT JOIN public.fin_cuentas_financieras cv ON cv.id_cuenta_financiera=e.id_cuenta_verificada
 LEFT JOIN public.pag_pagos pg ON pg.id_pago=x.id_pago
 LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 r ON r.id_solicitud=a.id_solicitud
 ), pagina AS (SELECT id_solicitud,recibido_en,estado,item FROM base ORDER BY recibido_en DESC,id_solicitud LIMIT 100),
 k AS (SELECT count(*) total,count(*) FILTER(WHERE estado='RECIBIDA') pendientes,
  count(*) FILTER(WHERE estado='OBSERVADA') observadas,count(*) FILTER(WHERE estado='VERIFICADA') verificadas,
  count(*) FILTER(WHERE estado='APLICADA') aplicadas,count(*) FILTER(WHERE estado='RECHAZADA') rechazadas,
  count(*) FILTER(WHERE estado='RECTIFICADA') rectificadas FROM base)
 SELECT jsonb_build_object('total',k.total,'limite',100,'indicadores',to_jsonb(k)-'total',
 'items',(SELECT coalesce(jsonb_agg(item||jsonb_build_object('estado',estado) ORDER BY recibido_en DESC,id_solicitud),'[]'::jsonb) FROM pagina))
 INTO resultado FROM k;
 RETURN resultado||jsonb_build_object('flujoHabilitado',sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1());
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_registrar_v1(p_actor bigint, p_carga uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r jsonb; a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s
 JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud) WHERE e.id_carga=p_carga AND e.id_actor=p_actor AND s.id_actor=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Carga no disponible.'; END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,a.id_venta);
 IF a.estado='APLICADA' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x WHERE x.id_carga=p_carga)
 THEN RETURN jsonb_build_object('idCarga',p_carga,'estado','APLICADA','aplicado',true); END IF;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 e WHERE e.id_carga=p_carga AND e.estado='PREPARADA' AND e.id_cuenta_declarada IS NULL) THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Seleccione la cuenta receptora antes de registrar.'; END IF;
 r:=sgi_finanzas_privado.sp_portal_prepago_registrar_evidencia_v1(p_actor,p_carga);
 IF r->>'estado'='RECIBIDA' THEN
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='CONFORME',actualizado_en=now()
 WHERE id_solicitud=a.id_solicitud AND estado='OBSERVADA';
 END IF;
 RETURN r;
END $function$;

CREATE OR REPLACE FUNCTION public.sp_portal_cliente_vouchers_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_operaciones jsonb;
  v_metodos jsonb;
  v_comprobantes jsonb;
  v_amortizaciones jsonb;
BEGIN
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVenta',(op.value->>'id_venta')::bigint,
    'codigoVenta',op.value->>'codigo_venta',
    'proyecto',op.value->>'proyecto',
    'manzana',op.value->>'manzana',
    'numeroLote',op.value->>'numero_lote',
    'planActivo',(op.value->'financiamiento'->>'idPlanPago') IS NOT NULL,
    'idPlan',(op.value->'financiamiento'->>'idPlanPago')::bigint,
    'saldoInicial',coalesce((op.value->'financiamiento'->>'saldoInicial')::numeric,0),
    'cuotas',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idCuota',c.id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),
        'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
        'saldo',public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota),
        'enRevision',sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(c.id_plan_pago,c.id_cuota,NULL::uuid) IS NULL
      ) ORDER BY c.numero_cuota)
      FROM public.pag_cuotas c
      JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
      WHERE c.id_plan_pago=(op.value->'financiamiento'->>'idPlanPago')::bigint
        AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA')
        AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
    ),'[]'::jsonb)
  ) ORDER BY (op.value->>'id_venta')::bigint),'[]'::jsonb)
  INTO v_operaciones
  FROM jsonb_array_elements(v_resumen->'operaciones') op(value);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idMetodoPago',m.id_metodo_pago,'nombre',m.nombre,'codigo',m.codigo)
    ORDER BY m.id_metodo_pago),'[]'::jsonb)
  INTO v_metodos
  FROM public.cfg_metodos_pago m WHERE m.activo;

  WITH autorizadas AS (
    SELECT DISTINCT (o.value->>'id_venta')::bigint AS id_venta
    FROM jsonb_array_elements(v_resumen->'operaciones') o(value)
  ), cargas AS (
    SELECT c.id_venta,c.id_cuota,c.id_pago,c.id_voucher,
      'CUOTA'::text AS destino
    FROM public.pag_cargas_voucher_cuota c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT c.id_venta,NULL::bigint,c.id_pago,c.id_voucher,
      'INICIAL'::text
    FROM public.pag_cargas_voucher_inicial_v1 c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT a.id_venta,NULL::bigint,x.id_pago,x.id_voucher,'PREPAGO'::text
    FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
    WHERE a.estado IN ('APLICADA','REVERTIDA')
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVoucher',v.id_voucher,'codigoVoucher',sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUO' WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INI' WHEN c.destino='PREPAGO' THEN 'PRE' WHEN p.id_reserva IS NOT NULL THEN 'SEP' ELSE 'OTR' END,v.id_voucher,v.fecha_creacion),
    'idVenta',p.id_venta,'codigoVenta',venta.codigo,
    'destino',c.destino,'numeroCuota',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(q.id_cuota),'idCuota',q.id_cuota,'idPlan',p.id_plan_pago,
    'estadoPrepago',CASE WHEN c.destino='PREPAGO' THEN (SELECT a.estado FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x USING(id_solicitud) WHERE x.id_pago=p.id_pago) END,
    'monto',p.monto,'metodoPago',mp.nombre,'cuentaDeclarada',(SELECT c.nombre FROM public.fin_cuentas_financieras c WHERE c.id_cuenta_financiera=p.id_cuenta_declarada),
    'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRegistro',to_char(v.fecha_carga AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRevision',CASE WHEN v.fecha_validacion IS NULL THEN NULL
      ELSE to_char(v.fecha_validacion AT TIME ZONE 'America/Lima','YYYY-MM-DD') END,
    'estadoVoucher',ev.codigo,'estadoPago',ep.codigo,
    'montoAplicado',coalesce((
      SELECT sum(a.monto_aplicado)
      FROM public.pag_aplicaciones_pago a
      WHERE a.id_pago=p.id_pago AND a.id_plan_pago=p.id_plan_pago
        AND a.activo AND ep.codigo='CONFIRMADO'
    ),0),
    'numeroOperacion',p.numero_operacion,
    'nombreArchivo',v.nombre_archivo_original,
    'motivoRechazo',CASE WHEN ev.codigo='RECHAZADO' THEN v.motivo_rechazo ELSE NULL END
  ) ORDER BY v.fecha_carga DESC,v.id_voucher DESC),'[]'::jsonb)
  INTO v_comprobantes
  FROM cargas c
  JOIN autorizadas propia ON propia.id_venta=c.id_venta
  JOIN public.pag_vouchers v ON v.id_voucher=c.id_voucher
    AND v.id_pago=c.id_pago AND v.activo
  JOIN public.pag_pagos p ON p.id_pago=c.id_pago
    AND p.id_venta=c.id_venta AND p.id_reserva IS NULL
  JOIN public.ven_ventas venta ON venta.id_venta=p.id_venta
  JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
  JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
  LEFT JOIN public.pag_cuotas q ON q.id_cuota=c.id_cuota
    AND q.id_plan_pago=p.id_plan_pago;

  -- Historial de evidencias de prepago: nunca fabrica un pago ni un voucher contable.
  SELECT coalesce(jsonb_agg(jsonb_build_object(
   'idSolicitud',a.id_solicitud,'idCarga',e.id_carga,'idVenta',a.id_venta,'codigoVenta',venta.codigo,
   'codigoSolicitud',sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(a.numero_publico,a.creado_en),
   'codigoPago',p.codigo,'idVoucher',x.id_voucher,'modalidad',a.modalidad,
   'estado',CASE WHEN x.id_solicitud IS NOT NULL AND rect.id_solicitud IS NOT NULL THEN 'RECTIFICADA' WHEN x.id_solicitud IS NOT NULL THEN 'APLICADA' ELSE e.estado END,
   'monto',e.monto_declarado,'fechaRegistro',to_char(e.recibido_en AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
   'fechaOperacion',e.fecha_declarada,'metodo',mp.nombre,'cuenta',coalesce(cd.nombre,cv.nombre),
   'numeroOperacion',e.numero_declarado,'nombreArchivo',e.nombre_archivo,'mensaje',e.mensaje,
   'capitalAntes',a.capital_antes,'capitalDespues',a.simulacion->'capitalDespues',
   'cuotaReferencia',a.simulacion->'cuotaReferencia','cantidadCuotas',a.simulacion->'cantidadCuotas',
   'ahorro',coalesce(a.simulacion->'ahorroTotalIntereses',a.simulacion->'ahorroEstimado')
  ) ORDER BY e.recibido_en DESC,e.id_carga),'[]'::jsonb)
  INTO v_amortizaciones
  FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a
  JOIN public.ven_ventas venta USING(id_venta)
  JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud)
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=e.id_metodo_pago
  LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_carga=e.id_carga
  LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 rect ON rect.id_solicitud=a.id_solicitud
  LEFT JOIN public.pag_pagos p ON p.id_pago=x.id_pago
  LEFT JOIN public.fin_cuentas_financieras cd ON cd.id_cuenta_financiera=e.id_cuenta_declarada
  LEFT JOIN public.fin_cuentas_financieras cv ON cv.id_cuenta_financiera=e.id_cuenta_verificada
  WHERE a.id_actor=p_actor AND e.id_actor=p_actor AND e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')
    AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'idVenta')::bigint=a.id_venta);
  RETURN jsonb_build_object(
    'operaciones',v_operaciones,'metodos',v_metodos,
    'cuentas',CASE WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'planActivo')::boolean) THEN sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1() ELSE '[]'::jsonb END,
    'amortizaciones',v_amortizaciones,'comprobantes',v_comprobantes,'total',jsonb_array_length(v_comprobantes),
    'moneda','PEN',
    'advertencia','Registrar un voucher no acredita ni descuenta una cuota. Finanzas revisa el archivo y solo las aplicaciones confirmadas reducen el saldo.'
  );
END;
$function$;
COMMIT;
