-- 189: situación de operaciones independiente de la etapa CRM.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.sp_crm_situaciones_comerciales_v1(p_actor bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere crm.view.'; END IF;
 RETURN (WITH visibles AS (
 SELECT p.id_prospecto,p.id_persona FROM public.crm_prospectos p
 WHERE public.fn_crm_puede_consultar_prospecto(p_actor,p.id_prospecto)
 ), operaciones AS (
 SELECT p.id_prospecto AS "idProspecto",cl.id_cliente AS "idCliente",
 (SELECT count(*) FROM public.ven_reservas r JOIN public.cfg_estados_reserva er USING(id_estado_reserva)
 WHERE r.id_persona=p.id_persona AND er.codigo='VIGENTE' AND r.fecha_vencimiento>now()
 AND NOT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) WHERE v.id_reserva=r.id_reserva AND ev.codigo<>'ANULADA')) AS "separacionesVigentes",
 (SELECT count(*) FROM public.ven_reservas r JOIN public.cfg_estados_reserva er USING(id_estado_reserva)
 WHERE r.id_persona=p.id_persona AND er.codigo='PENDIENTE' AND r.fecha_vencimiento>now()
 AND NOT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) WHERE v.id_reserva=r.id_reserva AND ev.codigo<>'ANULADA')) AS "separacionesPendientes",
 (SELECT count(DISTINCT v.id_venta) FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) JOIN public.ven_ventas_clientes vc USING(id_venta)
 WHERE vc.id_cliente=cl.id_cliente AND ev.codigo='PENDIENTE' AND NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v.id_venta)) AS "ventasFinanzas",
 (SELECT count(DISTINCT v.id_venta) FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) JOIN public.ven_ventas_clientes vc USING(id_venta)
 WHERE vc.id_cliente=cl.id_cliente AND ev.codigo='PENDIENTE' AND sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v.id_venta)) AS "ventasContrato"
 FROM visibles p LEFT JOIN public.crm_clientes cl ON cl.id_persona=p.id_persona AND cl.activo
 ) SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o."idProspecto"),'[]'::jsonb) FROM operaciones o);
END $fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_crm_situaciones_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_crm_situaciones_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
