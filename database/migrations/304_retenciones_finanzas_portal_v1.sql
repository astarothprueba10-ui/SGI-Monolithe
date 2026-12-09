-- 304: consultas de liquidaciones cerradas. No genera asientos ni movimientos de caja.
BEGIN;
CREATE FUNCTION sgi_asesores_privado.retenciones_cerradas_v1()
RETURNS TABLE(id_solicitud bigint,id_venta bigint,codigo_venta text,fecha_cierre timestamptz,moneda text,abonado numeric,comision_retenida numeric,administrativos numeric,tasa numeric,retencion numeric,devolucion numeric)
LANGUAGE sql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
 SELECT s.id_solicitud,s.id_venta,v.codigo::text,z.fecha_cierre,l.moneda::text,l.recibido,(d.calculo->>'comisionRetenida')::numeric,(d.calculo->>'administrativosRetenidos')::numeric,(d.calculo->>'tasaAdministrativa')::numeric,l.retencion,l.devolucion
 FROM public.crm_solicitudes_anulacion s
 JOIN public.ven_ventas v ON v.id_venta=s.id_venta
 JOIN public.crm_anulaciones_liquidaciones l ON l.id_solicitud=s.id_solicitud
 JOIN public.crm_anulaciones_regularizacion z ON z.id_solicitud=s.id_solicitud
 JOIN sgi_asesores_privado.anulaciones_retenciones_desglose d ON d.id_solicitud=s.id_solicitud AND d.version_propuesta=l.version_expediente AND d.huella_cobros=l.huella
 WHERE s.tipo_operacion='VENTA' AND s.categoria_motivo='DESISTIMIENTO_CLIENTE' AND s.estado='EJECUTADA' AND z.fecha_cierre IS NOT NULL
 AND l.retencion=(d.calculo->>'retencionTotal')::numeric AND l.devolucion=(d.calculo->>'devolucionPropuesta')::numeric AND l.recibido=(d.calculo->>'abonado')::numeric AND l.moneda=d.calculo->>'moneda'
 AND l.retencion=(d.calculo->>'comisionRetenida')::numeric+(d.calculo->>'administrativosRetenidos')::numeric
 AND ((l.devolucion=0 AND z.id_movimiento IS NULL) OR (l.devolucion>0 AND EXISTS(SELECT 1 FROM public.fin_movimientos m
 JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero)
 JOIN public.fin_categorias c USING(id_categoria) JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 JOIN public.fin_cuentas_financieras cf USING(id_cuenta_financiera) JOIN public.cfg_monedas mo USING(id_moneda)
 WHERE m.id_movimiento=z.id_movimiento AND e.codigo='CONFIRMADO' AND t.codigo='EGRESO' AND c.codigo='DEVOLUCION_ANULACION' AND m.monto=l.devolucion AND m.fecha_confirmacion IS NOT NULL AND m.id_usuario_confirmacion IS NOT NULL AND mo.codigo=l.moneda)));
$$;
CREATE FUNCTION public.sp_finanzas_retenciones_anulaciones_v1(p_actor bigint,p_desde date,p_hasta date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|No puede consultar liquidaciones de anulaciones.'; END IF;
 IF p_desde IS NULL OR p_hasta IS NULL OR p_desde>p_hasta OR p_hasta-p_desde>3660 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Periodo inválido.'; END IF;
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.moneda) FROM
 (SELECT r.moneda,count(*) AS casos,sum(r.abonado) AS abonado,sum(r.comision_retenida) AS "comisionRetenida",sum(r.administrativos) AS "administrativosRetenidos",sum(r.retencion) AS "retencionTotal",sum(r.devolucion) AS devolucion
 FROM sgi_asesores_privado.retenciones_cerradas_v1() r
 WHERE r.fecha_cierre>=(p_desde::timestamp AT TIME ZONE 'America/Lima') AND r.fecha_cierre<((p_hasta+1)::timestamp AT TIME ZONE 'America/Lima')
 AND coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,'VENTA'::varchar,r.id_venta),false)
 GROUP BY r.moneda) a),'[]'::jsonb),'desde',p_desde,'hasta',p_hasta,'tipo','DESGLOSE_NO_CAJA');
END $$;
CREATE FUNCTION public.sp_portal_cliente_retenciones_cerradas_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE propias jsonb;
BEGIN
 -- Reutiliza la fuente de identidad, acceso y titularidad del portal. No recibe venta/cliente del navegador.
 propias:=public.sp_portal_cliente_lotes_contratos_v1(p_actor);
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(jsonb_build_object('codigoExpediente','ANU-'||lpad(r.id_solicitud::text,6,'0'),'idVenta',r.id_venta,'codigoVenta',r.codigo_venta,'fechaCierre',r.fecha_cierre,'moneda',r.moneda,'abonado',r.abonado,'comisionRetenida',r.comision_retenida,'administrativosRetenidos',r.administrativos,'tasaAdministrativa',r.tasa,'retencionTotal',r.retencion,'devolucion',r.devolucion) ORDER BY r.fecha_cierre DESC,r.id_solicitud DESC)
 FROM sgi_asesores_privado.retenciones_cerradas_v1() r WHERE EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(propias->'items','[]'::jsonb)) x(item) WHERE (x.item->>'idVenta')::bigint=r.id_venta AND (x.item->>'esTitular')::boolean IS TRUE)),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.retenciones_cerradas_v1() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_finanzas_retenciones_anulaciones_v1(bigint,date,date),public.sp_portal_cliente_retenciones_cerradas_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_finanzas_retenciones_anulaciones_v1(bigint,date,date),public.sp_portal_cliente_retenciones_cerradas_v1(bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
