-- 246: integración del flujo monetario, sin activar política ni gate.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1()
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RETURN false; END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
 RETURN true;
EXCEPTION WHEN raise_exception THEN
 IF SQLERRM LIKE 'PREPAGO_POLITICA_NO_APROBADA|%' THEN RETURN false; END IF;
 RAISE;
END $$;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_exigir_flujo_v1()
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
BEGIN
 IF NOT sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1()
 THEN RAISE EXCEPTION 'PREPAGO_EJECUCION_BLOQUEADA|El flujo de amortizacion no esta habilitado.'; END IF;
END $$;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor bigint,p_venta bigint)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE r jsonb;
BEGIN
 r:=public.sp_portal_cliente_resumen_v1(p_actor);
 IF p_venta IS NULL OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'operaciones') j WHERE (j->>'id_venta')::bigint=p_venta)
 THEN RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible.'; END IF;
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_estado_v1(p_actor bigint,p_venta bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE items jsonb; metodos jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p_venta);
 SELECT coalesce(jsonb_agg(t.item ORDER BY t.creado_en DESC,t.id_solicitud),'[]'::jsonb) INTO items FROM (
 SELECT a.id_solicitud,a.creado_en,sgi_finanzas_privado.fn_prepago_cotizacion_json_v1(a)||
 jsonb_build_object('evidencia',CASE WHEN e.id_carga IS NULL THEN NULL ELSE
 sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e)||jsonb_build_object('idMetodoPago',e.id_metodo_pago,'nombreArchivo',e.nombre_archivo,'numeroOperacion',e.numero_declarado,'expiraEn',e.expira_en) END,
 'aplicada',x.id_solicitud IS NOT NULL AND r.id_solicitud IS NULL,'rectificada',r.id_solicitud IS NOT NULL) item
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
 RETURN jsonb_build_object('habilitado',sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1(),'items',items,'metodos',metodos);
END $$;
-- Selección por cantidad, calculada en servidor sobre el plan vigente.
CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_cotizar_v1(
 p_actor bigint,p_solicitud uuid,p_venta bigint,p_plan bigint,p_modalidad text,p_cantidad integer,p_monto numeric,p_corte date)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE v_plan bigint; abono numeric; n bigint; r jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p_venta);
 IF p_solicitud IS NULL OR p_plan IS NULL OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
 OR p_corte IS DISTINCT FROM (now() AT TIME ZONE 'America/Lima')::date
 OR p_modalidad IS NULL OR p_modalidad NOT IN ('REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL')
 OR (p_modalidad='LIQUIDACION_TOTAL' AND p_cantidad IS NOT NULL)
 OR (p_modalidad<>'LIQUIDACION_TOTAL' AND (p_cantidad IS NULL OR p_cantidad NOT BETWEEN 1 AND 36))
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Actualice y revise la propuesta.'; END IF;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=p_venta FOR UPDATE;
 SELECT id_plan_pago INTO v_plan FROM public.pag_planes_pago WHERE id_venta=p_venta AND es_vigente FOR UPDATE;
 IF v_plan IS DISTINCT FROM p_plan THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|El plan cambio.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a WHERE a.id_venta=p_venta
 AND a.id_solicitud<>p_solicitud AND (a.estado IN ('CONFORME','EN_REVISION','OBSERVADA') OR
 (a.estado='SIMULADA' AND a.fecha_corte=p_corte)))
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Existe una amortizacion abierta; consulte su estado.'; END IF;
 IF p_modalidad<>'LIQUIDACION_TOTAL' THEN
 SELECT count(*),sum(q.monto_cuota) INTO n,abono FROM (
 SELECT c.monto_cuota FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
 WHERE c.id_plan_pago=p_plan AND ec.codigo='PENDIENTE' AND c.fecha_vencimiento>p_corte
 AND c.monto_capital>0 AND c.monto_cuota=public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)
 ORDER BY c.fecha_vencimiento,c.numero_cuota LIMIT p_cantidad) q;
 IF n<>p_cantidad THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Las cuotas seleccionadas cambiaron.'; END IF;
 END IF;
 r:=sgi_finanzas_privado.sp_portal_prepago_cotizar_v1(p_actor,p_solicitud,p_venta,p_modalidad,abono);
 IF (r->>'montoCotizado')::numeric IS DISTINCT FROM p_monto OR (r->>'fechaCorte')::date IS DISTINCT FROM p_corte
 OR (r->>'idPlan')::bigint IS DISTINCT FROM p_plan
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|La proyeccion cambio; vuelva a simular.'; END IF;
 RETURN r;
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_conformar_v1(p_actor bigint,p_solicitud uuid,p_monto numeric)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog AS $$
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 RETURN sgi_finanzas_privado.sp_portal_prepago_conformar_v1(p_actor,p_solicitud,p_monto);
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_cancelar_v1(p_actor bigint,p_solicitud uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_solicitud=p_solicitud AND s.id_actor=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Cotizacion no disponible.'; END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,a.id_venta);
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s WHERE s.id_solicitud=p_solicitud AND s.id_actor=p_actor FOR UPDATE;
 IF a.estado='EXPIRADA' THEN RETURN jsonb_build_object('estado','EXPIRADA'); END IF;
 IF a.estado<>'SIMULADA' OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 e WHERE e.id_solicitud=p_solicitud)
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|No se puede cancelar una propuesta aceptada o documentada.'; END IF;
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='EXPIRADA',actualizado_en=now() WHERE id_solicitud=p_solicitud;
 INSERT INTO sgi_finanzas_privado.pag_eventos_prepago_v1(id_evento,id_solicitud,id_actor,tipo,detalle)
 VALUES(gen_random_uuid(),p_solicitud,p_actor,'EXPIRACION',jsonb_build_object('motivo','CANCELADA_POR_CLIENTE'));
 RETURN jsonb_build_object('estado','EXPIRADA');
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_preparar_v1(
 p_actor bigint,p_solicitud uuid,p_carga uuid,p_metodo integer,p_fecha date,p_numero text,p_monto numeric,p_nombre text,p_mime text,p_bytes bigint)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 IF NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE id_metodo_pago=p_metodo AND activo AND codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN'))
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Medio no habilitado para amortizacion.'; END IF;
 RETURN sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(p_actor,p_solicitud,p_carga,p_metodo,p_fecha,p_numero,p_monto,p_nombre,p_mime,p_bytes);
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_registrar_v1(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE r jsonb; a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_exigir_flujo_v1();
 SELECT s.* INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 s
 JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud) WHERE e.id_carga=p_carga AND e.id_actor=p_actor AND s.id_actor=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Carga no disponible.'; END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,a.id_venta);
 IF a.estado='APLICADA' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x WHERE x.id_carga=p_carga)
 THEN RETURN jsonb_build_object('idCarga',p_carga,'estado','APLICADA','aplicado',true); END IF;
 r:=sgi_finanzas_privado.sp_portal_prepago_registrar_evidencia_v1(p_actor,p_carga);
 IF r->>'estado'='RECIBIDA' THEN
 UPDATE sgi_finanzas_privado.pag_solicitudes_prepago_v1 SET estado='CONFORME',actualizado_en=now()
 WHERE id_solicitud=a.id_solicitud AND estado='OBSERVADA';
 END IF;
 RETURN r;
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_flujo_archivo_v1(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 SELECT z.* INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_carga=p_carga
 AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA');
 IF NOT FOUND OR NOT sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e)
 THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Archivo privado no disponible.'; END IF;
 RETURN jsonb_build_object('bucket','vouchers-ventas-private','claveArchivo',e.clave_archivo,'nombreArchivo',e.nombre_archivo);
END $$;
-- Un único acto de aprobación: revisión bancaria y aplicación atómica en la misma transacción.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_flujo_revisar_v1(
 p_actor bigint,p_carga uuid,p_decision text,p_mensaje text,p_cuenta bigint,p_fecha date,p_numero text,p_monto numeric)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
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
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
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
END $$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(p_actor bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE resultado jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 WITH base AS (
 SELECT a.id_solicitud,e.recibido_en,
  CASE WHEN r.id_solicitud IS NOT NULL THEN 'RECTIFICADA'
       WHEN x.id_solicitud IS NOT NULL THEN 'APLICADA' ELSE e.estado END estado,
  jsonb_build_object('idSolicitud',a.id_solicitud,'idCarga',e.id_carga,'codigoVenta',v.codigo,
   'modalidad',a.modalidad,'fechaDeclarada',e.fecha_declarada,'fechaVerificada',e.fecha_verificada,
   'fechaRecepcion',e.recibido_en,'montoDeclarado',e.monto_declarado,'montoVerificado',e.monto_verificado,
   'montoCotizado',a.monto_declarado,'capitalAntes',a.capital_antes,'capitalExtraordinario',a.capital_extraordinario,
   'capitalDespues',a.simulacion->'capitalDespues','interesDevengado',a.interes_devengado,
   'ahorroEstimado',a.simulacion->'ahorroEstimado','versionEvidencia',e.numero_version,'versionPlan',pp.numero_version,
   'codigoMetodo',mp.codigo,'nombreArchivo',e.nombre_archivo,'numeroOperacion',e.numero_declarado,'mensaje',e.mensaje,
   'planVigente',pp.es_vigente,'ingresoAplicado',x.ingreso,'idPago',x.id_pago) item
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_origen
 JOIN LATERAL (
  SELECT z.id_carga,z.estado,z.recibido_en,z.fecha_declarada,z.fecha_verificada,z.monto_declarado,
         z.monto_verificado,z.id_metodo_pago,z.numero_version,z.nombre_archivo,z.numero_declarado,z.mensaje
  FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud
  AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA') ORDER BY z.numero_version DESC LIMIT 1
 ) e ON true
 JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=e.id_metodo_pago
 LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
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
END $$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1(),sgi_finanzas_privado.fn_prepago_exigir_flujo_v1(),sgi_finanzas_privado.fn_prepago_venta_propia_v1(bigint,bigint),
 sgi_finanzas_privado.sp_portal_prepago_flujo_estado_v1(bigint,bigint),
 sgi_finanzas_privado.sp_portal_prepago_flujo_cotizar_v1(bigint,uuid,bigint,bigint,text,integer,numeric,date),
 sgi_finanzas_privado.sp_portal_prepago_flujo_conformar_v1(bigint,uuid,numeric),
 sgi_finanzas_privado.sp_portal_prepago_flujo_cancelar_v1(bigint,uuid),
 sgi_finanzas_privado.sp_portal_prepago_flujo_preparar_v1(bigint,uuid,uuid,integer,date,text,numeric,text,text,bigint),
 sgi_finanzas_privado.sp_portal_prepago_flujo_registrar_v1(bigint,uuid),
 sgi_finanzas_privado.sp_fin_prepago_flujo_archivo_v1(bigint,uuid),
 sgi_finanzas_privado.sp_fin_prepago_flujo_revisar_v1(bigint,uuid,text,text,bigint,date,text,numeric)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_portal_prepago_flujo_estado_v1(bigint,bigint),
 sgi_finanzas_privado.sp_portal_prepago_flujo_cotizar_v1(bigint,uuid,bigint,bigint,text,integer,numeric,date),
 sgi_finanzas_privado.sp_portal_prepago_flujo_conformar_v1(bigint,uuid,numeric),
 sgi_finanzas_privado.sp_portal_prepago_flujo_cancelar_v1(bigint,uuid),
 sgi_finanzas_privado.sp_portal_prepago_flujo_preparar_v1(bigint,uuid,uuid,integer,date,text,numeric,text,text,bigint),
 sgi_finanzas_privado.sp_portal_prepago_flujo_registrar_v1(bigint,uuid),
 sgi_finanzas_privado.sp_fin_prepago_flujo_archivo_v1(bigint,uuid),
 sgi_finanzas_privado.sp_fin_prepago_flujo_revisar_v1(bigint,uuid,text,text,bigint,date,text,numeric)
 TO sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_crono jsonb;
 v_vouchers jsonb;
 v_docs jsonb;
 v_items jsonb;
BEGIN
 -- No leer notificaciones RRHH ni las generadas en fechas anteriores:
 -- las alertas dependen siempre de saldos y estados actuales del propio plan.
 v_crono:=public.sp_portal_cliente_cronograma_v1(p_actor);
 v_vouchers:=public.sp_portal_cliente_vouchers_v1(p_actor);
 v_docs:=public.sp_portal_cliente_documentos_v1(p_actor);
 WITH fuentes AS (
  SELECT
   'CUOTA_'||(q.value->>'estadoCalculado')||':'||(q.value->>'idCuota') AS id,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'CUOTA_VENCIDA'
        ELSE 'CUOTA_PROXIMA' END tipo,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'critico'
        ELSE 'atencion' END nivel,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'Cuota vencida'
        ELSE 'Próximo vencimiento' END titulo,
   'Compra '||(op.value->>'codigoVenta')||', cuota '||(q.value->>'numero')||
     ': saldo S/ '||to_char(((q.value->>'saldoCuota'))::numeric,'FM999999999.00')||
     ', vence el '||(q.value->>'fechaVencimiento')||'.' AS detalle,
   '/portal/cronograma'::text ruta,'Ver cronograma'::text accion,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 1 ELSE 3 END prioridad,
   (q.value->>'fechaVencimiento') AS fecha_evento
  FROM jsonb_array_elements(v_crono->'items') op(value)
  CROSS JOIN LATERAL jsonb_array_elements(op.value->'cuotas') q(value)
  WHERE ((q.value->>'saldoCuota'))::numeric>0
    AND (((q.value->>'cuotaAtrasada'))::boolean
         OR ((q.value->>'proxima7Dias'))::boolean)
  UNION ALL
  SELECT 'VOUCHER:'||(v.value->>'idVoucher'),
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'VOUCHER_RECHAZADO'
        ELSE 'VOUCHER_PENDIENTE' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'critico' ELSE 'info' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'Voucher rechazado'
        ELSE 'Voucher en revisión' END,
   'Compra '||(v.value->>'codigoVenta')||CASE WHEN v.value->>'destino'='CUOTA' THEN ', cuota '||coalesce(v.value->>'numeroCuota','') WHEN v.value->>'destino'='INICIAL' THEN ', inicial' ELSE '' END||': '||
     CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO'
       THEN 'Finanzas rechazó el comprobante. '||
          coalesce(nullif((v.value->>'motivoRechazo'),''),'Revise el expediente.')
       ELSE 'El comprobante fue recibido y no reduce el saldo hasta su aplicación.' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN '/portal/pagos?reintento='||(v.value->>'idVoucher') ELSE '/portal/pagos' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN 'Registrar nuevo comprobante' ELSE 'Ver comprobantes' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 2 ELSE 4 END,
   coalesce(v.value->>'fechaRevision',v.value->>'fechaRegistro')
  FROM jsonb_array_elements(v_vouchers->'comprobantes') v(value)
  WHERE (v.value->>'estadoVoucher') IN ('PENDIENTE','RECHAZADO')
  AND v.value->>'destino'<>'PREPAGO'
  AND ((v.value->>'estadoVoucher')='PENDIENTE' OR EXISTS (
   SELECT 1 FROM jsonb_array_elements(v_vouchers->'operaciones') op(value)
   WHERE op.value->>'idVenta'=v.value->>'idVenta' AND (op.value->>'planActivo')::boolean
     AND op.value->>'idPlan'=v.value->>'idPlan'
     AND ((v.value->>'destino'='INICIAL' AND (op.value->>'saldoInicial')::numeric>0)
     OR (v.value->>'destino'='CUOTA' AND EXISTS(SELECT 1 FROM jsonb_array_elements(op.value->'cuotas') c(value)
           WHERE c.value->>'idCuota'=v.value->>'idCuota' AND (c.value->>'saldo')::numeric>0)))
  ))
  UNION ALL
  SELECT 'ATENCION_PREPAGO:'||a.id_solicitud::text||':'||a.version_revision::text,
    'ATENCION_PREPAGO',CASE WHEN a.estado='REQUIERE_INFORMACION' THEN 'atencion' ELSE 'info' END,
    CASE a.estado WHEN 'RECIBIDA' THEN 'Consulta de amortización recibida' WHEN 'EN_REVISION' THEN 'Consulta en revisión'
      WHEN 'REQUIERE_INFORMACION' THEN 'Finanzas solicita información' WHEN 'ATENDIDA' THEN 'Atención de amortización finalizada' ELSE 'Atención de amortización cancelada' END,
    'Compra '||v.codigo||': '||coalesce(nullif(btrim(a.mensaje_finanzas),''),'Consulta el estado de tu solicitud.')||' No constituye confirmación de pago.',
    '/portal/cronograma?venta='||a.id_venta::text,'Ver atención',CASE WHEN a.estado='REQUIERE_INFORMACION' THEN 2 ELSE 4 END,
    to_char(a.actualizado_en AT TIME ZONE 'America/Lima','YYYY-MM-DD')
  FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
  WHERE a.id_actor=p_actor AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_crono->'items') o(value) WHERE o.value->>'idVenta'=a.id_venta::text)
    AND (a.estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION') OR a.actualizado_en>=now()-interval '30 days')
  UNION ALL
  SELECT 'OPERACION_PREPAGO:'||a.id_solicitud::text||':'||e.id_carga::text||':'||s.estado,
    'OPERACION_PREPAGO',CASE WHEN s.estado IN ('OBSERVADA','RECHAZADA','RECTIFICADA') THEN 'atencion' ELSE 'info' END,
    CASE s.estado WHEN 'APLICADA' THEN 'Amortización aprobada y aplicada' WHEN 'RECTIFICADA' THEN 'Amortización rectificada'
      WHEN 'OBSERVADA' THEN 'Comprobante de amortización observado' WHEN 'RECHAZADA' THEN 'Comprobante de amortización rechazado'
      WHEN 'VERIFICADA' THEN 'Comprobante verificado, pendiente de aplicación' ELSE 'Comprobante de amortización recibido' END,
    'Compra '||v.codigo||': '||CASE WHEN s.estado='APLICADA' THEN 'Consulta tu cronograma actualizado.'
      WHEN s.estado='RECTIFICADA' THEN 'Consulta el estado actualizado de tu financiamiento.'
      ELSE coalesce(nullif(btrim(e.mensaje),''),'Consulta el estado de tu comprobante.')||' El comprobante por sí solo no reduce el saldo.' END,
    '/portal/cronograma?venta='||a.id_venta::text,'Ver amortización',
    CASE WHEN s.estado IN ('OBSERVADA','RECHAZADA','RECTIFICADA') THEN 2 ELSE 4 END,
    to_char(s.fecha AT TIME ZONE 'America/Lima','YYYY-MM-DD')
  FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
  JOIN LATERAL (SELECT z.id_carga,z.estado,z.mensaje,z.recibido_en,z.revisado_en FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z
   WHERE z.id_solicitud=a.id_solicitud AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA') ORDER BY z.numero_version DESC LIMIT 1) e ON true
  LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
  LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 r ON r.id_solicitud=a.id_solicitud
  CROSS JOIN LATERAL (SELECT CASE WHEN r.id_solicitud IS NOT NULL THEN 'RECTIFICADA' WHEN x.id_solicitud IS NOT NULL THEN 'APLICADA' ELSE e.estado END estado,
   coalesce(r.creado_en,x.creado_en,e.revisado_en,e.recibido_en) fecha) s
  WHERE a.id_actor=p_actor AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_crono->'items') o(value) WHERE o.value->>'idVenta'=a.id_venta::text)
    AND (s.estado IN ('RECIBIDA','OBSERVADA','VERIFICADA') OR s.fecha>=now()-interval '30 days')
  UNION ALL
  SELECT 'DOCUMENTO:'||(d.value->>'tipo')||':'||(d.value->>'idDocumento'),
    'DOCUMENTO_PUBLICADO','info','Documento disponible',
    'Compra '||(d.value->>'codigoVenta')||': '||(d.value->>'nombre')||
      ' publicado para consulta privada.',
    '/portal/documentos','Ver documentos',5,(d.value->>'fechaPublicacion')
  FROM jsonb_array_elements(v_docs->'items') d(value)
  WHERE ((d.value->>'fechaPublicacion'))::date
    BETWEEN (now() AT TIME ZONE 'America/Lima')::date-7
        AND (now() AT TIME ZONE 'America/Lima')::date
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',f.id,'tipo',f.tipo,'nivel',f.nivel,
   'titulo',f.titulo,'detalle',f.detalle,'ruta',f.ruta,'accion',f.accion,'fechaEvento',f.fecha_evento
 ) ORDER BY f.prioridad,f.fecha_evento,f.id),'[]'::jsonb)
 INTO v_items FROM (SELECT * FROM fuentes ORDER BY prioridad,fecha_evento,id LIMIT 100) f;
 RETURN jsonb_build_object('items',v_items,'total',jsonb_array_length(v_items),
   'fechaCorte',v_crono->>'fechaCorte',
   'fuente','CRONOGRAMA_VOUCHERS_DOCUMENTOS_REALES');
END;
$function$;
COMMIT;
