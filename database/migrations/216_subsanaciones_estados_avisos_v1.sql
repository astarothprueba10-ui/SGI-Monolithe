-- 216: clasificación comercial y avisos derivados. No cambia estados técnicos ni datos comerciales.
BEGIN;
CREATE OR REPLACE FUNCTION public.fn_crm_estado_visible_operacion_v1(p_actor bigint,p_tipo text,p_id bigint,p_estado text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
DECLARE v_motivo text; v_estado text:=p_estado;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false) THEN
  RAISE EXCEPTION 'DENEGADO|Consulta comercial no autorizada.';
 END IF;
 IF p_tipo='VENTA' THEN
  IF NOT public.fn_crm_puede_consultar_venta_v1(p_actor,p_id) THEN RETURN '{}'::jsonb; END IF;
  IF p_estado IN ('PENDIENTE','CONTRATADA') THEN
   SELECT o.motivo INTO v_motivo FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(p_id) o ORDER BY o.fecha DESC,o.id_observacion DESC LIMIT 1;
   IF FOUND THEN v_estado:='OBSERVADA'; END IF;
  END IF;
 ELSIF p_tipo='SEPARACION' THEN
  IF NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false) OR public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,p_id)) THEN RETURN '{}'::jsonb; END IF;
  IF p_estado='REQUIERE_REVISION' THEN
   v_estado:='OBSERVADA';
   SELECT v.motivo_rechazo INTO v_motivo FROM public.ven_separaciones_grupo_lotes_v1 gl JOIN public.pag_separaciones_grupo_abonos_v1 ga USING(id_grupo) JOIN public.pag_vouchers v USING(id_pago) JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
   WHERE gl.id_reserva=p_id AND v.activo AND ev.codigo='RECHAZADO' ORDER BY v.fecha_validacion DESC NULLS LAST,v.id_voucher DESC LIMIT 1;
  ELSIF p_estado='CANCELADA' THEN
   SELECT v.motivo_rechazo INTO v_motivo FROM public.pag_pagos p JOIN public.pag_vouchers v USING(id_pago) JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) JOIN public.cfg_estados_pago ep USING(id_estado_pago)
   JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
   WHERE p.id_reserva=p_id AND v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL
   AND EXISTS(SELECT 1 FROM public.inm_lotes_historial_estado h WHERE h.id_lote=r.id_lote AND h.fecha_cambio=v.fecha_validacion AND h.motivo LIKE 'Voucher rechazado - separacion '||p_id||':%')
   AND NOT EXISTS(SELECT 1 FROM public.pag_pagos pp JOIN public.cfg_estados_pago ee USING(id_estado_pago) WHERE pp.id_reserva=p_id AND ee.codigo='CONFIRMADO')
   AND NOT EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.id_reserva=p_id AND s.estado='EJECUTADA')
   ORDER BY v.fecha_validacion DESC NULLS LAST,v.id_voucher DESC LIMIT 1;
   IF FOUND THEN v_estado:='RECHAZADA'; END IF;
  END IF;
 ELSE RETURN '{}'::jsonb; END IF;
 RETURN jsonb_build_object('estado_visible',v_estado,'motivo_observacion',v_motivo);
END;
$fn$;
REVOKE ALL ON FUNCTION public.fn_crm_estado_visible_operacion_v1(bigint,text,bigint,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.fn_crm_estado_visible_operacion_v1(bigint,text,bigint,text) TO sgi_backend_user,sigi_app_user,service_role;

CREATE OR REPLACE FUNCTION public.sp_crm_listar_operaciones_v1(p_actor bigint, p_tipo text, p_busqueda text, p_pagina integer, p_tamano integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor <= 0
 OR NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor, 'sales.view'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|No autorizado para consultar operaciones comerciales.'; END IF;
 p_tipo := UPPER(BTRIM(COALESCE(p_tipo,'')));
 p_busqueda := LOWER(BTRIM(COALESCE(p_busqueda,'')));
 IF p_tipo NOT IN ('','VENTA','SEPARACION') THEN
  RAISE EXCEPTION 'DATOS_INVALIDOS|Tipo de operacion invalido.'; END IF;
 IF CHAR_LENGTH(p_busqueda)>120
 OR p_pagina IS NULL OR p_pagina<1 OR p_pagina>100000
 OR p_tamano IS NULL OR p_tamano<1 OR p_tamano>100 THEN
  RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de operaciones invalidos.'; END IF;
 WITH contexto AS (
                    SELECT p_actor AS actor,
                           p_tipo AS tipo,
                           p_busqueda AS busqueda
                ), autorizacion AS (
                    SELECT c.*,
                           EXISTS (
                               SELECT 1 FROM public.seg_usuarios_roles ur
                               JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
                               WHERE ur.id_usuario=c.actor AND ur.activo
                                 AND ur.fecha_revocacion IS NULL AND rol.activo
                                 AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'sales.scope_all'::varchar),false)
                           ) AS acceso_global
                    FROM contexto c
                ), operaciones AS (
                    SELECT v.id_venta AS id, 'VENTA'::text AS tipo,
                           v.codigo::text AS codigo, l.id_lote AS id_lote,
                           l.codigo::text AS lote, proyecto.nombre::text AS proyecto,
                           concat_ws(' ',per.nombres,per.apellido_paterno,
                                     per.apellido_materno)::text AS comprador,
                           doc.numero_documento::text AS documento,
                           modalidad.codigo::text AS modalidad,
                           v.precio_venta AS monto,
                           estado.codigo::text AS estado,
                           v.fecha_venta AS fecha,
                           NULL::timestamptz AS fecha_vencimiento,
                           contrato.codigo::text AS contrato,
                           estado_contrato.codigo::text AS estado_contrato,
                           NULLIF(concat_ws(' ',ad.nombres,ad.apellido_paterno,
                                          ad.apellido_materno),'')::text AS asesor,
                           NULL::text AS metodo_pago
                    FROM public.ven_ventas v
                    JOIN public.inm_lotes l ON l.id_lote=v.id_lote
                    JOIN public.inm_proyectos proyecto ON proyecto.id_proyecto=l.id_proyecto
                    JOIN public.cfg_modalidades_venta modalidad
                      ON modalidad.id_modalidad_venta=v.id_modalidad_venta
                    JOIN public.cfg_estados_venta estado
                      ON estado.id_estado_venta=v.id_estado_venta
                    LEFT JOIN public.ven_ventas_clientes vc
                      ON vc.id_venta=v.id_venta AND vc.titular
                    LEFT JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
                    LEFT JOIN public.core_personas per ON per.id_persona=cl.id_persona
                    LEFT JOIN LATERAL (
                        SELECT d.numero_documento
                        FROM public.core_personas_documentos d
                        WHERE d.id_persona=per.id_persona AND d.principal AND d.activo
                        ORDER BY d.id_persona_documento DESC LIMIT 1
                    ) doc ON true
                    LEFT JOIN LATERAL (
                        SELECT c.codigo,c.id_estado_contrato
                        FROM public.ven_contratos c WHERE c.id_venta=v.id_venta
                        ORDER BY c.id_contrato DESC LIMIT 1
                    ) contrato ON true
                    LEFT JOIN public.cfg_estados_contrato estado_contrato
                      ON estado_contrato.id_estado_contrato=contrato.id_estado_contrato
                    LEFT JOIN LATERAL (
                        SELECT va.id_asesor
                        FROM public.com_ventas_asesores va
                        WHERE va.id_venta=v.id_venta
                        ORDER BY va.es_principal DESC,va.id_venta_asesor LIMIT 1
                    ) va ON true
                    LEFT JOIN public.com_asesores asesor ON asesor.id_asesor=va.id_asesor
                    LEFT JOIN public.core_personas ad ON ad.id_persona=asesor.id_persona
                    CROSS JOIN autorizacion a
                    WHERE public.fn_usuario_tiene_permiso_seguridad(
                        a.actor, 'sales.view'::varchar)
                      AND (a.acceso_global OR v.id_usuario_registro=a.actor
                           OR EXISTS (
                              SELECT 1 FROM public.com_ventas_asesores x
                              JOIN public.com_asesores ca ON ca.id_asesor=x.id_asesor
                              JOIN public.seg_usuarios u ON u.id_persona=ca.id_persona
                              WHERE x.id_venta=v.id_venta AND u.id_usuario=a.actor
                           ))
                    UNION ALL
                    SELECT r.id_reserva, 'SEPARACION'::text, r.codigo::text,
                           l.id_lote, l.codigo::text, proyecto.nombre::text,
                           concat_ws(' ',per.nombres,per.apellido_paterno,
                                     per.apellido_materno)::text,
                           doc.numero_documento::text,
                           COALESCE(
                               (SELECT mv.codigo::text
                                FROM public.ven_ventas vv
                                JOIN public.cfg_modalidades_venta mv
                                  ON mv.id_modalidad_venta=vv.id_modalidad_venta
                                WHERE vv.id_reserva=r.id_reserva
                                ORDER BY vv.fecha_venta DESC, vv.id_venta DESC
                                LIMIT 1),
                               r.modalidad_prevista::text
                           ) AS modalidad, r.monto_reserva, estado.codigo::text,
                           r.fecha_reserva, r.fecha_vencimiento,
                           NULL::text, NULL::text,
                           (
                               SELECT NULLIF(concat_ws(' ', ap.nombres, ap.apellido_paterno,
                                                      ap.apellido_materno), '')::text
                               FROM public.crm_prospectos pro
                               JOIN public.crm_prospectos_intereses pi
                                 ON pi.id_prospecto=pro.id_prospecto
                                AND pi.id_proyecto=l.id_proyecto
                               JOIN public.com_asignaciones_prospecto asep
                                 ON asep.id_prospecto=pro.id_prospecto
                               JOIN public.com_asesores ca
                                 ON ca.id_asesor=asep.id_asesor
                               JOIN public.core_personas ap
                                 ON ap.id_persona=ca.id_persona
                               WHERE pro.id_persona=r.id_persona
                                 AND asep.fecha_asignacion<=r.fecha_reserva
                                 AND (asep.fecha_fin IS NULL OR asep.fecha_fin>r.fecha_reserva)
                               ORDER BY asep.fecha_asignacion DESC, asep.id_asignacion_prospecto DESC
                               LIMIT 1
                           )::text AS asesor,
                           public.fn_crm_metodo_pago_reserva_v2(a.actor,r.id_reserva) AS metodo_pago
                    FROM public.ven_reservas r
                    JOIN public.inm_lotes l ON l.id_lote=r.id_lote
                    JOIN public.inm_proyectos proyecto ON proyecto.id_proyecto=l.id_proyecto
                    JOIN public.core_personas per ON per.id_persona=r.id_persona
                    JOIN public.cfg_estados_reserva estado
                      ON estado.id_estado_reserva=r.id_estado_reserva
                    LEFT JOIN LATERAL (
                        SELECT d.numero_documento
                        FROM public.core_personas_documentos d
                        WHERE d.id_persona=per.id_persona AND d.principal AND d.activo
                        ORDER BY d.id_persona_documento DESC LIMIT 1
                    ) doc ON true
                    CROSS JOIN autorizacion a
                    WHERE public.fn_usuario_tiene_permiso_seguridad(
                        a.actor, 'sales.view'::varchar)
                      AND (a.acceso_global
                           OR EXISTS (
                               SELECT 1 FROM public.crm_prospectos p
                               JOIN public.crm_prospectos_intereses i
                                 ON i.id_prospecto=p.id_prospecto
                                AND i.id_proyecto=l.id_proyecto AND i.activo
                               WHERE p.id_persona=r.id_persona
                                 AND public.fn_crm_puede_consultar_prospecto(
                                     a.actor,p.id_prospecto)
                           ))
                      
                ), con_grupo AS (
 SELECT op.*, CASE WHEN op.tipo='SEPARACION' THEN public.fn_crm_grupo_operacion_sep_v1(a.actor,op.id) END AS grupo
 FROM operaciones op CROSS JOIN autorizacion a
 ), grupos AS (
 SELECT grupo->>'idGrupo' AS id_grupo,min(id) AS representante,
 string_agg(lote, ', ' ORDER BY id) AS lotes,
 string_agg(DISTINCT proyecto, ' / ' ORDER BY proyecto) AS proyectos,
 string_agg(codigo, ', ' ORDER BY id) AS codigos,
 sum(monto) AS monto_total,min(fecha_vencimiento) FILTER(WHERE estado IN ('PENDIENTE','VIGENTE')) AS vencimiento_abierto,
 string_agg(DISTINCT metodo_pago,' / ' ORDER BY metodo_pago) AS metodos,
 CASE WHEN bool_or(grupo->>'estado'='REQUIERE_REVISION') AND bool_or(estado IN ('PENDIENTE','VIGENTE')) THEN 'REQUIERE_REVISION'
 WHEN count(DISTINCT estado)=1 THEN min(estado) ELSE 'ESTADOS_MIXTOS' END AS estado_grupo,
 jsonb_agg(jsonb_build_object('idReserva',id,'codigo',codigo,'lote',lote,'proyecto',proyecto,'monto',monto,'estado',estado,'fechaVencimiento',fecha_vencimiento) ORDER BY id) AS integrantes
 FROM con_grupo WHERE grupo IS NOT NULL GROUP BY grupo->>'idGrupo'
 ), agrupadas AS (
 SELECT op.id,op.fecha,op.tipo,op.codigo,coalesce(g.lotes,op.lote) AS lote,coalesce(g.proyectos,op.proyecto) AS proyecto,op.comprador,g.codigos,
 (to_jsonb(op)-'grupo') || CASE WHEN g.id_grupo IS NULL THEN '{}'::jsonb ELSE
 jsonb_build_object('id_grupo',g.id_grupo,'lotes_grupo',g.integrantes,'lote',g.lotes,'proyecto',g.proyectos,'monto',g.monto_total,
 'metodo_pago',g.metodos,'estado',g.estado_grupo,'fecha_vencimiento',g.vencimiento_abierto) END AS item
 FROM con_grupo op LEFT JOIN grupos g ON g.id_grupo=op.grupo->>'idGrupo'
 WHERE g.id_grupo IS NULL OR op.id=g.representante
 ), filtradas AS (
 SELECT op.* FROM agrupadas op CROSS JOIN autorizacion a
 WHERE (a.tipo='' OR op.tipo=a.tipo) AND (a.busqueda='' OR lower(op.codigo) LIKE '%'||a.busqueda||'%'
 OR lower(op.lote) LIKE '%'||a.busqueda||'%' OR lower(op.proyecto) LIKE '%'||a.busqueda||'%'
 OR lower(op.comprador) LIKE '%'||a.busqueda||'%' OR lower(coalesce(op.codigos,'')) LIKE '%'||a.busqueda||'%')
 )
 SELECT jsonb_build_object('items',coalesce((SELECT jsonb_agg(f.item || public.fn_crm_estado_visible_operacion_v1(p_actor,f.tipo,f.id,f.item->>'estado') ORDER BY f.fecha DESC,f.id DESC)
 FROM (SELECT * FROM filtradas ORDER BY fecha DESC,id DESC LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)) f),'[]'::jsonb),
 'total',(SELECT count(*) FROM filtradas),'pagina',p_pagina,'tamano',p_tamano,
 'paginas',ceil((SELECT count(*) FROM filtradas)::numeric/p_tamano)::integer) INTO v_resultado;
 RETURN v_resultado;
END;
$function$;
CREATE OR REPLACE FUNCTION public.sp_crm_avisos_comerciales_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 IF NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false) OR (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false))) THEN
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
  UNION
  SELECT 'venta-observada:'||o.id_observacion,'Comprobante de venta observado',
   v.codigo||' · Motivo: '||o.motivo,o.fecha,'/ventas?tab=subsanaciones&operacion=VENTA-'||v.id_venta
  FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta)
  CROSS JOIN LATERAL sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta) o
  WHERE e.codigo IN ('PENDIENTE','CONTRATADA') AND public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
    AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
      OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=v.id_venta AND va.es_principal))
  UNION
  SELECT 'venta-subsanada:'||s.id_carga,'Subsanación de venta recibida',
    v.codigo||' · Comprobante corregido, pendiente de nueva revisión.',s.finalizado_en,'/finanzas'
  FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
  JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_venta e USING(id_estado_venta)
  JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=s.id_comprobante_resultado
  WHERE s.finalizado_en IS NOT NULL AND c.estado_revision='PENDIENTE' AND e.codigo IN ('PENDIENTE','CONTRATADA')
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
    AND EXISTS(SELECT 1 FROM actor) AND s.id_actor<>p_actor
  UNION
  SELECT 'cuota-rechazada:'||v.id_voucher,'Pago de cuota rechazado',
    ve.codigo||' · Motivo: '||coalesce(v.motivo_rechazo,'Consulte el comprobante.'),v.fecha_validacion,'/financiamiento'
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
  JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago)
  JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
  WHERE v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO' AND p.id_plan_pago IS NOT NULL AND p.id_reserva IS NULL
    AND v.fecha_validacion>=now()-interval '30 days'
    AND public.fn_crm_puede_consultar_venta_v1(p_actor,ve.id_venta)
    AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
      OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=ve.id_venta AND va.es_principal))
 )
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id),'[]'::jsonb))
 FROM (SELECT * FROM avisos ORDER BY fecha DESC,id LIMIT 100) x
 );
END; $function$;
COMMIT;
