-- 212: avisos comerciales derivados de cierres confirmados. Sin modificar expedientes ni insertar movimientos.
BEGIN;
CREATE OR REPLACE FUNCTION public.sp_crm_avisos_comerciales_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false) THEN
 RAISE EXCEPTION 'DENEGADO|Se requiere sales.view.'; END IF;
 RETURN (
 WITH actor AS (
  SELECT u.id_usuario,u.id_persona,a.id_asesor
  FROM public.seg_usuarios u JOIN public.cfg_estados_usuario eu USING(id_estado_usuario)
  LEFT JOIN public.com_asesores a ON a.id_persona=u.id_persona AND a.fecha_inicio<=CURRENT_DATE AND (a.fecha_fin IS NULL OR a.fecha_fin>=CURRENT_DATE)
    AND EXISTS(SELECT 1 FROM public.cfg_estados_asesor ea WHERE ea.id_estado_asesor=a.id_estado_asesor AND ea.activo AND ea.permite_operar)
  WHERE u.id_usuario=p_actor AND eu.codigo='ACTIVO'
 ), cierres AS (
  SELECT s.id_solicitud,s.tipo_operacion,s.id_venta,s.id_reserva,coalesce(z.fecha_cierre,s.fecha_ejecucion) fecha,
    coalesce(v.codigo,r.codigo) operacion,coalesce(v.id_lote,r.id_lote) id_lote,
    coalesce(titular.id_persona,r.id_persona) id_cliente_persona,
    (coalesce(z.liberar_lote,false) OR EXISTS(SELECT 1 FROM public.crm_anulaciones_historial h WHERE h.id_solicitud=s.id_solicitud
      AND h.evento='ANULACION_EJECUTADA' AND h.estados_despues->>'estadoLote'='DISPONIBLE')) libera
  FROM public.crm_solicitudes_anulacion s
  LEFT JOIN public.crm_anulaciones_regularizacion z USING(id_solicitud)
  LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
  LEFT JOIN public.ven_reservas r ON r.id_reserva=coalesce(s.id_reserva,v.id_reserva)
  LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
  WHERE s.estado='EJECUTADA' AND coalesce(z.fecha_cierre,s.fecha_ejecucion)>=now()-interval '30 days'
 ), liberados AS (
  SELECT DISTINCT ON (c.id_lote) c.id_solicitud,c.fecha,l.codigo lote,pr.nombre proyecto
  FROM cierres c JOIN public.inm_lotes l ON l.id_lote=c.id_lote
  JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
  JOIN public.cfg_estados_lote el USING(id_estado_lote)
  WHERE el.codigo='DISPONIBLE' AND l.activo
  AND (SELECT max(h.fecha_cambio) FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.id_estado_nuevo=l.id_estado_lote)=c.fecha
  AND (c.libera OR EXISTS(SELECT 1 FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.fecha_cambio=c.fecha AND h.id_estado_nuevo=l.id_estado_lote AND h.id_estado_anterior IS DISTINCT FROM h.id_estado_nuevo))
  ORDER BY c.id_lote,c.fecha DESC,c.id_solicitud DESC
 ), avisos AS (
  SELECT 'reserva:'||n.id_notificacion id,n.titulo::text titulo,n.mensaje::text mensaje,n.fecha_generacion fecha,n.url_destino::text ruta
  FROM public.not_notificaciones n JOIN public.cfg_tipos_notificacion t USING(id_tipo_notificacion)
  JOIN actor a ON a.id_persona=n.id_persona
  WHERE n.activo AND n.referencia_modulo='CRM' AND ((t.codigo='RESERVA_VENCIDA' AND n.referencia_entidad='RESERVA') OR (t.codigo='GENERAL' AND n.referencia_entidad='CAMBIO_RESERVA'))
  AND (n.fecha_expiracion IS NULL OR n.fecha_expiracion>now())
  UNION
  SELECT 'lote-liberado:'||l.id_solicitud,'Lote disponible nuevamente',
   'El lote '||l.lote||' del proyecto '||l.proyecto||' se encuentra disponible nuevamente para su comercialización.',l.fecha,'/plano'
  FROM liberados l WHERE EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'lots.view'::varchar),false)
  UNION
  SELECT 'cliente-anulado:'||c.id_solicitud,'Operación de cliente anulada',
   'La operación '||c.operacion||' de tu cliente fue anulada. Consulta el expediente ANU-'||lpad(c.id_solicitud::text,6,'0')||'.',c.fecha,
   CASE WHEN public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,c.tipo_operacion,coalesce(c.id_venta,c.id_reserva))
     THEN '/anulaciones?expediente='||c.id_solicitud ELSE '/ventas' END
  FROM cierres c JOIN public.inm_lotes l ON l.id_lote=c.id_lote
  WHERE EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL AND (
   (c.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.com_ventas_asesores va WHERE va.id_venta=c.id_venta AND va.id_asesor=a.id_asesor AND va.es_principal))
   OR (c.tipo_operacion='SEPARACION' AND EXISTS(
     SELECT 1 FROM public.crm_prospectos pro
     JOIN public.crm_prospectos_intereses i ON i.id_prospecto=pro.id_prospecto AND i.id_proyecto=l.id_proyecto AND i.activo
     JOIN public.com_asignaciones_prospecto ap ON ap.id_prospecto=pro.id_prospecto AND ap.id_asesor=a.id_asesor
     WHERE pro.id_persona=c.id_cliente_persona AND ap.fecha_fin IS NULL AND ap.fecha_asignacion<=c.fecha
       AND public.fn_crm_puede_consultar_prospecto(p_actor,pro.id_prospecto)
   ))
  ))
 )
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id),'[]'::jsonb))
 FROM (SELECT * FROM avisos ORDER BY fecha DESC,id LIMIT 100) x
 );
END; $function$;

REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sgi_backend_user,sigi_app_user;
COMMIT;
