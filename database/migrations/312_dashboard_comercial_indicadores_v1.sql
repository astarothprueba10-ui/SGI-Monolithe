-- 312: indicadores comerciales del dashboard por identidad y rol.
-- Sin cambios en ventas, liquidaciones ni motor de comisiones.
BEGIN;
CREATE SCHEMA IF NOT EXISTS sgi_dashboard_privado;
REVOKE ALL ON SCHEMA sgi_dashboard_privado FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA sgi_dashboard_privado TO sigi_app_user,sgi_backend_user,service_role;

CREATE OR REPLACE FUNCTION sgi_dashboard_privado.comercial_v1(
 p_actor bigint,p_rol text,p_desde timestamptz,p_hasta timestamptz,p_proyecto bigint DEFAULT NULL
) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE v_ventas boolean; v_comisiones boolean; v_propio boolean; resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_rol IS NULL
 OR p_rol NOT IN ('GERENCIA','ASESOR','SUPERVISOR_COMERCIAL','FINANZAS','RRHH')
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'dashboard.view'),false)
 OR NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol)
  WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo=p_rol)
 THEN RAISE EXCEPTION 'DASHBOARD_DENEGADO|No autorizado para este dashboard.'; END IF;
 IF p_desde IS NULL OR p_hasta IS NULL OR NOT isfinite(p_desde) OR NOT isfinite(p_hasta)
 OR p_hasta<=p_desde OR p_hasta-p_desde>interval '366 days' OR (p_proyecto IS NOT NULL AND p_proyecto<=0)
 THEN RAISE EXCEPTION 'DASHBOARD_INVALIDO|Seleccione un rango de hasta 366 días y un proyecto válido.'; END IF;
 v_propio:=p_rol='ASESOR';
 v_ventas:=p_rol IN ('GERENCIA','ASESOR','SUPERVISOR_COMERCIAL','FINANZAS')
   AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'),false);
 v_comisiones:=(v_propio AND v_ventas) OR (p_rol IN ('GERENCIA','RRHH')
   AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'advisors.view'),false));
 WITH propios AS (
   SELECT a.id_asesor FROM public.com_asesores a JOIN public.seg_usuarios u USING(id_persona)
   WHERE u.id_usuario=p_actor
 ), ventas AS (
   SELECT v.id_venta,trim(m.codigo) moneda,
     CASE WHEN v_propio THEN round(v.precio_venta*participacion.pct/100,2) ELSE v.precio_venta END importe
   FROM public.ven_ventas v
   JOIN public.inm_lotes l ON l.id_lote=v.id_lote
   JOIN public.cfg_monedas m ON m.id_moneda=v.id_moneda
   JOIN public.cfg_estados_venta e ON e.id_estado_venta=v.id_estado_venta
   LEFT JOIN LATERAL (
     SELECT sum(va.porcentaje_participacion) pct FROM public.com_ventas_asesores va
     WHERE va.id_venta=v.id_venta AND va.id_asesor IN (SELECT id_asesor FROM propios)
   ) participacion ON v_propio
   WHERE v_ventas AND e.codigo IN ('CONTRATADA','COMPLETADA')
     AND v.fecha_venta>=p_desde AND v.fecha_venta<p_hasta
     AND (p_proyecto IS NULL OR l.id_proyecto=p_proyecto)
     AND public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
     AND (NOT v_propio OR participacion.pct IS NOT NULL)
 ), comisiones AS (
   SELECT co.id_comision,trim(m.codigo) moneda,co.monto_comision_final monto,
     co.fecha_generacion,co.fecha_pago,e.codigo estado,
     CASE WHEN e.codigo='ANULADA' THEN 'ANULADA'
          WHEN e.codigo='PAGADA' THEN 'PAGADA'
          WHEN sgi_asesores_privado.anulacion_bloqueante(v.id_venta) IS NOT NULL THEN 'BLOQUEADA'
          WHEN EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos q
             WHERE q.tipo='COMISION' AND q.origen=co.id_comision AND q.activo) THEN 'RESERVADA'
          ELSE e.codigo END situacion
   FROM public.com_comisiones co
   JOIN public.com_ventas_asesores va ON va.id_venta_asesor=co.id_venta_asesor
   JOIN public.ven_ventas v ON v.id_venta=va.id_venta
   JOIN public.inm_lotes l ON l.id_lote=v.id_lote
   JOIN public.cfg_monedas m ON m.id_moneda=co.id_moneda
   JOIN public.cfg_estados_comision e ON e.id_estado_comision=co.id_estado_comision
   WHERE v_comisiones AND co.snapshot_motor IS NOT NULL
     AND (p_proyecto IS NULL OR l.id_proyecto=p_proyecto)
     AND (NOT v_propio OR va.id_asesor IN (SELECT id_asesor FROM propios))
     AND ((co.fecha_generacion>=p_desde AND co.fecha_generacion<p_hasta)
          OR (co.fecha_pago>=p_desde AND co.fecha_pago<p_hasta))
 ), totales_ventas AS (
   SELECT moneda,count(*) cantidad,sum(importe) importe FROM ventas GROUP BY moneda
 ), totales_comisiones AS (
   SELECT moneda,
     coalesce(sum(monto) FILTER(WHERE estado<>'ANULADA' AND fecha_generacion>=p_desde AND fecha_generacion<p_hasta),0) generadas,
     coalesce(sum(monto) FILTER(WHERE estado='PAGADA' AND fecha_pago>=p_desde AND fecha_pago<p_hasta),0) pagadas,
     coalesce(sum(monto) FILTER(WHERE situacion='APROBADA'),0) aprobadas,
     coalesce(sum(monto) FILTER(WHERE situacion='BLOQUEADA'),0) bloqueadas,
     coalesce(sum(monto) FILTER(WHERE situacion='RESERVADA'),0) reservadas
   FROM comisiones GROUP BY moneda
 ), situaciones AS (
   SELECT situacion,count(*) cantidad FROM comisiones GROUP BY situacion
 )
 SELECT jsonb_build_object('ventasDisponibles',v_ventas,'comisionesDisponibles',v_comisiones,
   'ventas',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY moneda) FROM totales_ventas t),'[]'::jsonb),
   'comisiones',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY moneda) FROM totales_comisiones t),'[]'::jsonb),
   'situaciones',coalesce((SELECT jsonb_agg(to_jsonb(t) ORDER BY situacion) FROM situaciones t),'[]'::jsonb))
 INTO resultado;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION sgi_dashboard_privado.comercial_v1(bigint,text,timestamptz,timestamptz,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_dashboard_privado.comercial_v1(bigint,text,timestamptz,timestamptz,bigint) TO sigi_app_user,sgi_backend_user,service_role;
COMMIT;
