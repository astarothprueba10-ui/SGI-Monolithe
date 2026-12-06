-- 245: lectura operativa de comprobantes de prepago; no concede escrituras.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(p_actor bigint)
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
   'nombreArchivo',e.nombre_archivo,'numeroOperacion',e.numero_declarado,'mensaje',e.mensaje,
   'planVigente',pp.es_vigente,'ingresoAplicado',x.ingreso,'idPago',x.id_pago) item
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_origen
 JOIN LATERAL (
  SELECT z.id_carga,z.estado,z.recibido_en,z.fecha_declarada,z.fecha_verificada,z.monto_declarado,
         z.monto_verificado,z.numero_version,z.nombre_archivo,z.numero_declarado,z.mensaje
  FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z WHERE z.id_solicitud=a.id_solicitud
  AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA') ORDER BY z.numero_version DESC LIMIT 1
 ) e ON true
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
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(bigint)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(bigint) TO sigi_app_user,sgi_backend_user;
-- Mantener los controles de diagnóstico internos; incluir inicial y reserva en conciliación.
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(p_actor bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE items jsonb;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
 WITH base AS (
 SELECT pp.id_plan_pago,pp.id_venta,v.codigo codigo_venta,pp.numero_version,
 pp.tasa_interes_pct,pp.politica_financiera_snapshot IS NOT NULL AS tiene_snapshot,
 EXISTS(SELECT 1 FROM public.ven_contratos c JOIN public.cfg_estados_contrato e USING(id_estado_contrato)
 WHERE c.id_venta=pp.id_venta AND c.fecha_firma IS NOT NULL AND e.codigo='VIGENTE') AS contrato_firmado,
 EXISTS(SELECT 1 FROM public.ven_contratos c JOIN public.cfg_estados_contrato e USING(id_estado_contrato)
 JOIN public.ven_contratos_aprobaciones a USING(id_contrato)
 JOIN public.ven_contratos_archivos ar ON ar.id_contrato_archivo=a.id_contrato_archivo AND ar.id_contrato=c.id_contrato
 WHERE c.id_venta=pp.id_venta AND c.fecha_firma IS NOT NULL AND e.codigo='VIGENTE' AND a.firma_revisada AND ar.vigente) AS evidencia_firma,
 coalesce(q.parciales,0) parciales,coalesce(q.exigibles,0) exigibles,coalesce(q.adelantadas,0) adelantadas,
 ((sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(pp.id_venta)->>'inicialPorConciliar')::numeric IS DISTINCT FROM 0::numeric
 OR (pp.monto_reserva_aplicada>0 AND (v.id_reserva IS NULL OR coalesce(public.fn_sep_credito_venta_confirmado_v1(pp.id_venta,v.id_reserva),0)<pp.monto_reserva_aplicada))
 OR EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
 WHERE p.id_venta=pp.id_venta AND p.id_plan_pago IS NOT NULL AND (e.codigo='REGISTRADO' OR (e.codigo='CONFIRMADO' AND p.monto IS DISTINCT FROM
 (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo))))) pagos_por_conciliar
 FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
 JOIN public.ven_ventas v USING(id_venta)
 LEFT JOIN LATERAL (
 SELECT count(*) FILTER(WHERE z.saldo>0 AND z.saldo<z.monto_cuota) parciales,
 count(*) FILTER(WHERE z.saldo>0 AND z.fecha_vencimiento<=(now() AT TIME ZONE 'America/Lima')::date) exigibles,
 count(*) FILTER(WHERE z.saldo=0 AND z.fecha_vencimiento>(now() AT TIME ZONE 'America/Lima')::date) adelantadas
 FROM (SELECT c.monto_cuota,c.fecha_vencimiento,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
 WHERE c.id_plan_pago=pp.id_plan_pago AND ec.codigo<>'ANULADA') z
 ) q ON true
 WHERE pp.es_vigente AND ep.codigo='ACTIVO'
 )
 SELECT coalesce(jsonb_agg(to_jsonb(b)||jsonb_build_object('requiereRevisionContractual',NOT b.tiene_snapshot OR NOT b.evidencia_firma)
 ORDER BY b.id_venta),'[]'::jsonb) INTO items FROM base b;
 RETURN jsonb_build_object('items',items,'total',jsonb_array_length(items),'diagnostico',true,
 'advertencia','Indicadores de revision; no prueban por si solos la elegibilidad ni la tasa contractual.');
END $$;
COMMIT;
