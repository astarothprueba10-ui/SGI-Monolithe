-- Mostrar reservas y cobros reales en los módulos de origen.
CREATE OR REPLACE FUNCTION public.sp_asesores_comisiones_listar_v3(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.view');
 RETURN coalesce((SELECT jsonb_agg(x.item||jsonb_build_object(
 'bloqueada',s.id_solicitud IS NOT NULL AND x.item->>'estado_comision' IN ('Pendiente','Aprobada'),
 'id_liquidacion',q.id_liquidacion,'estado_liquidacion',q.estado,'id_solicitud_anulacion',s.id_solicitud,'estado_anulacion',s.estado,
 'estado_recuperacion',r.estado,'id_recuperacion',r.id_recuperacion,
 'motivo_anulacion',c.motivo_anulacion,'anulado_por',sgi_asesores_privado.nombre_actor(c.id_usuario_anulacion))
 ORDER BY c.id_comision DESC)
 FROM jsonb_array_elements(public.sp_asesores_comisiones_listar_v2(p_actor)) x(item)
 JOIN public.com_comisiones c ON c.id_comision=(x.item->>'id_comision')::bigint JOIN public.com_ventas_asesores va USING(id_venta_asesor)
 LEFT JOIN LATERAL (SELECT l.id_liquidacion,l.estado FROM sgi_asesores_privado.liquidacion_conceptos lc JOIN sgi_asesores_privado.liquidaciones l USING(id_liquidacion) WHERE lc.tipo='COMISION' AND lc.origen=c.id_comision AND lc.activo LIMIT 1) q ON true
 LEFT JOIN public.crm_solicitudes_anulacion s ON s.id_solicitud=sgi_asesores_privado.anulacion_bloqueante(va.id_venta)
 LEFT JOIN sgi_asesores_privado.recuperaciones r USING(id_comision)),'[]'::jsonb);
END $function$
;
CREATE OR REPLACE FUNCTION public.sp_asesores_recuperaciones_listar_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."idRecuperacion" DESC) FROM (
 SELECT r.id_recuperacion "idRecuperacion",r.id_comision "idComision",r.id_solicitud "idSolicitud",c.codigo "codigoComision",v.codigo "codigoVenta",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,
 trim(m.codigo) moneda,r.monto_comision "montoComision",r.monto_pagado "montoPagado",r.estado,r.decision,r.monto_autorizado "montoAutorizado",s.cobrado "montoCobrado",s.reservado "montoPorConfirmar",CASE WHEN r.monto_autorizado IS NOT NULL THEN r.monto_autorizado-s.cobrado END "saldoRecuperacion",r.motivo,sgi_asesores_privado.nombre_actor(r.actor_decision) responsable,r.fecha_decision "fechaDecision",r.creado_en "creadoEn"
 FROM sgi_asesores_privado.recuperaciones r JOIN public.com_comisiones c USING(id_comision) JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.ven_ventas v USING(id_venta)
 JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=r.id_moneda
 CROSS JOIN LATERAL (SELECT coalesce(sum(o.monto) FILTER(WHERE o.estado='CONFIRMADO'),0) cobrado,coalesce(sum(o.monto) FILTER(WHERE o.estado='PENDIENTE'),0) reservado FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='RECUPERACION' AND o.origen=r.id_recuperacion)s
 ) x),'[]'::jsonb);
END $function$
;
