-- 232: respuesta consistente de evidencia y diagnostico contractual de solo lectura.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_evidencia_json_v1(
 e sgi_finanzas_privado.pag_evidencias_prepago_v1)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('idCarga',e.id_carga,'idSolicitud',e.id_solicitud,'version',e.numero_version,
 'estado',e.estado,'fechaDeclarada',e.fecha_declarada,'montoDeclarado',e.monto_declarado,
 'fechaVerificada',e.fecha_verificada,'montoVerificado',e.monto_verificado,'mensaje',e.mensaje,
 'pagoRegistrado',false,'aplicado',false,
 'requiereRecotizacion',e.estado='VERIFICADA' AND
    (e.fecha_verificada IS DISTINCT FROM a.fecha_corte OR e.monto_verificado IS DISTINCT FROM a.monto_declarado))
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a WHERE a.id_solicitud=e.id_solicitud
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_evidencia_json_v1(sgi_finanzas_privado.pag_evidencias_prepago_v1)
FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(p_actor bigint)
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
 EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
 WHERE p.id_plan_pago=pp.id_plan_pago AND (e.codigo='REGISTRADO' OR (e.codigo='CONFIRMADO' AND p.monto IS DISTINCT FROM
 (SELECT coalesce(sum(a.monto_aplicado),0) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo)))) pagos_por_conciliar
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
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(bigint)
FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
