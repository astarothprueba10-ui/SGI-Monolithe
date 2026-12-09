CREATE OR REPLACE FUNCTION public.sp_asesores_comisiones_listar_v3(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.view');
 RETURN coalesce((SELECT jsonb_agg(x.item||jsonb_build_object(
 'id_proyecto',l.id_proyecto,'proyecto_nombre',pr.nombre,'id_lote',l.id_lote,
 'bloqueada',s.id_solicitud IS NOT NULL AND x.item->>'estado_comision' IN ('Pendiente','Aprobada'),
 'id_liquidacion',q.id_liquidacion,'estado_liquidacion',q.estado,'id_solicitud_anulacion',s.id_solicitud,'estado_anulacion',s.estado,
 'estado_recuperacion',r.estado,'id_recuperacion',r.id_recuperacion,
 'motivo_anulacion',c.motivo_anulacion,'anulado_por',sgi_asesores_privado.nombre_actor(c.id_usuario_anulacion))
 ORDER BY c.id_comision DESC)
 FROM jsonb_array_elements(public.sp_asesores_comisiones_listar_v2(p_actor)) x(item)
 JOIN public.com_comisiones c ON c.id_comision=(x.item->>'id_comision')::bigint JOIN public.com_ventas_asesores va USING(id_venta_asesor)
 JOIN public.ven_ventas v ON v.id_venta=va.id_venta JOIN public.inm_lotes l ON l.id_lote=v.id_lote LEFT JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 LEFT JOIN LATERAL (SELECT l.id_liquidacion,l.estado FROM sgi_asesores_privado.liquidacion_conceptos lc JOIN sgi_asesores_privado.liquidaciones l USING(id_liquidacion) WHERE lc.tipo='COMISION' AND lc.origen=c.id_comision AND lc.activo LIMIT 1) q ON true
 LEFT JOIN public.crm_solicitudes_anulacion s ON s.id_solicitud=sgi_asesores_privado.anulacion_bloqueante(va.id_venta)
 LEFT JOIN sgi_asesores_privado.recuperaciones r USING(id_comision)),'[]'::jsonb);
END $function$
;
