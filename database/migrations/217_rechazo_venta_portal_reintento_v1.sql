-- 217: rechazo definitivo protegido y recuperación de comprobantes del portal.
BEGIN;
CREATE TABLE IF NOT EXISTS sgi_finanzas_privado.ventas_rechazos_definitivos_v1 (
 id_venta bigint PRIMARY KEY REFERENCES public.ven_ventas(id_venta),
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 motivo text NOT NULL CHECK (length(btrim(motivo)) BETWEEN 10 AND 250),
 fecha timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_finanzas_privado.ventas_rechazos_definitivos_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.ventas_rechazos_definitivos_v1 FROM PUBLIC,anon,authenticated,sgi_backend_user,sigi_app_user;

CREATE OR REPLACE FUNCTION public.sp_fin_rechazar_venta_pendiente_v1(p_actor bigint, p_venta bigint, p_motivo character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  x_lote bigint;
  x_reserva bigint;
  x_estado_lote integer;
  x_estado_nombre varchar;
  x_venta_codigo varchar;
  x_contrato bigint;
  x_contrato_codigo varchar;
  x_plan bigint;
  x_prospecto bigint;
  x_estado integer;
  x_lote_disponible integer;
  x_contrato_anulado integer;
  x_reserva_cancelada integer;
  x_plan_anulado integer;
  x_otra_venta boolean;
  x_otra_reserva boolean;
  x_tipo_seguimiento integer;
BEGIN
  IF p_actor IS NULL OR p_actor<=0 OR p_venta IS NULL OR p_venta<=0
     OR p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 10 AND 250 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Venta y motivo de 10-250 caracteres requeridos.';
  END IF;
  IF NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
     AND public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta)) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere revisión financiera con alcance comercial global.';
  END IF;

  IF EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.ven_separaciones_grupo_lotes_v1 g USING(id_reserva) WHERE v.id_venta=p_venta) THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|La venta tiene una reserva acumulada. Solicite revisión financiera; no se libera el lote automáticamente.';
  END IF;
  SELECT id_lote INTO x_lote FROM public.ven_ventas WHERE id_venta=p_venta;
  IF x_lote IS NULL THEN
    RAISE EXCEPTION 'VENTA_NO_EXISTE|No existe la venta.';
  END IF;

  SELECT l.id_estado_lote,el.codigo INTO x_estado_lote,x_estado_nombre
  FROM public.inm_lotes l
  JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
  WHERE l.id_lote=x_lote FOR UPDATE OF l;

  IF x_estado_nombre IS DISTINCT FROM 'RESERVADO' THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|El lote ya no esta reservado.';
  END IF;

  SELECT v.codigo,v.id_reserva INTO x_venta_codigo,x_reserva
  FROM public.ven_ventas v
  JOIN public.cfg_estados_venta e ON e.id_estado_venta=v.id_estado_venta
  WHERE v.id_venta=p_venta AND e.codigo='PENDIENTE'
    AND v.codigo LIKE 'VTA-PND-%' FOR UPDATE OF v;
  IF x_venta_codigo IS NULL THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|Solo se anulan las nuevas ventas pendientes.';
  END IF;

  SELECT c.id_contrato,c.codigo INTO x_contrato,x_contrato_codigo
  FROM public.ven_contratos c
  JOIN public.cfg_estados_contrato e ON e.id_estado_contrato=c.id_estado_contrato
  WHERE c.id_venta=p_venta AND e.codigo='PENDIENTE_FIRMA' AND c.fecha_firma IS NULL
  FOR UPDATE OF c;
  IF x_contrato IS NULL OR
    (SELECT count(*) FROM public.ven_contratos WHERE id_venta=p_venta)<>1 THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|El contrato no esta pendiente de firma.';
  END IF;

  -- Mismo bloqueo que conciliación: no liberar un lote con dinero recibido.
  PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=p_venta FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago)
     WHERE (pg.id_venta=p_venta OR (x_reserva IS NOT NULL AND pg.id_reserva=x_reserva))
     AND ep.codigo='CONFIRMADO' AND pg.monto>0)
  THEN RAISE EXCEPTION 'VENTA_NO_CANCELABLE|Hay dinero confirmado; la anulación y liberación requieren resolución financiera.'; END IF;

  -- Rechazo definitivo solo de ventas declaradas sin cobros válidos registrados.
  -- Si existe un pago pendiente/confirmado o una evidencia aprobada, resolver antes por conciliación/anulaciones.
  PERFORM 1 FROM public.pag_pagos p WHERE p.id_venta=p_venta OR p.id_reserva=x_reserva
     OR p.id_plan_pago IN (SELECT id_plan_pago FROM public.pag_planes_pago WHERE id_venta=p_venta) FOR UPDATE;
  IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
    WHERE (p.id_venta=p_venta OR p.id_reserva=x_reserva OR p.id_plan_pago IN (SELECT id_plan_pago FROM public.pag_planes_pago WHERE id_venta=p_venta))
      AND (e.codigo<>'ANULADO' OR p.fecha_confirmacion IS NOT NULL OR EXISTS(SELECT 1 FROM public.fin_movimientos m WHERE m.id_pago=p.id_pago)))
    OR EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes c WHERE c.id_venta=p_venta AND c.estado_revision='APROBADO')
  THEN RAISE EXCEPTION 'VENTA_NO_CANCELABLE|Existen cobros o evidencias aprobadas. Resuelva los pagos antes del rechazo o use Anulaciones.'; END IF;

  SELECT p.id_plan_pago INTO x_plan
  FROM public.pag_planes_pago p
  JOIN public.cfg_estados_plan_pago e ON e.id_estado_plan_pago=p.id_estado_plan_pago
  WHERE p.id_venta=p_venta AND e.codigo='PENDIENTE' AND p.es_vigente
  FOR UPDATE OF p;
  IF (SELECT count(*) FROM public.pag_planes_pago WHERE id_venta=p_venta)
     <> (CASE WHEN x_plan IS NULL THEN 0 ELSE 1 END)
     OR EXISTS (SELECT 1 FROM public.pag_cuotas WHERE id_plan_pago=x_plan) THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|Existe actividad en el plan de pago.';
  END IF;

  SELECT id_estado_venta INTO STRICT x_estado FROM public.cfg_estados_venta
  WHERE codigo='ANULADA' AND activo;
  SELECT id_estado_contrato INTO STRICT x_contrato_anulado
  FROM public.cfg_estados_contrato WHERE codigo='ANULADO' AND activo;
  SELECT id_estado_lote INTO STRICT x_lote_disponible
  FROM public.cfg_estados_lote WHERE codigo='DISPONIBLE' AND activo;
  SELECT id_estado_reserva INTO STRICT x_reserva_cancelada
  FROM public.cfg_estados_reserva WHERE codigo='CANCELADA' AND activo;
  IF x_plan IS NOT NULL THEN
    SELECT id_estado_plan_pago INTO STRICT x_plan_anulado
    FROM public.cfg_estados_plan_pago WHERE codigo='ANULADO' AND activo;
  END IF;

  INSERT INTO sgi_finanzas_privado.ventas_rechazos_definitivos_v1(id_venta,id_actor,motivo)
  VALUES(p_venta,p_actor,btrim(p_motivo));
  UPDATE public.ven_ventas SET id_estado_venta=x_estado,
    observaciones=concat_ws(' / ',nullif(observaciones,''),
      'RECHAZADA por usuario '||p_actor||': '||btrim(p_motivo)),
    fecha_actualizacion=now()
  WHERE id_venta=p_venta;

  UPDATE public.ven_contratos
  SET id_estado_contrato=x_contrato_anulado,
    observaciones=concat_ws(' / ',nullif(observaciones,''),
      'ANULADO: '||btrim(p_motivo)),fecha_actualizacion=now()
  WHERE id_contrato=x_contrato;

  IF x_plan IS NOT NULL THEN
    UPDATE public.pag_planes_pago
    SET id_estado_plan_pago=x_plan_anulado,es_vigente=false,
      fecha_cierre=now(),motivo_cierre=left(btrim(p_motivo),255),
      fecha_actualizacion=now()
    WHERE id_plan_pago=x_plan;
  END IF;

  IF x_reserva IS NOT NULL THEN
    UPDATE public.ven_reservas r
    SET id_estado_reserva=x_reserva_cancelada,fecha_actualizacion=now()
    WHERE r.id_reserva=x_reserva AND r.id_lote=x_lote AND
      EXISTS (SELECT 1 FROM public.cfg_estados_reserva er
              WHERE er.id_estado_reserva=r.id_estado_reserva AND er.codigo='CONVERTIDA');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.ven_ventas v
    JOIN public.cfg_estados_venta e ON e.id_estado_venta=v.id_estado_venta
    WHERE v.id_lote=x_lote AND v.id_venta<>p_venta AND e.codigo<>'ANULADA'
  ) INTO x_otra_venta;

  SELECT EXISTS (
    SELECT 1 FROM public.ven_reservas r
    JOIN public.cfg_estados_reserva e ON e.id_estado_reserva=r.id_estado_reserva
    WHERE r.id_lote=x_lote AND e.codigo='VIGENTE' AND r.fecha_vencimiento>now()
  ) INTO x_otra_reserva;

  IF NOT x_otra_venta AND NOT x_otra_reserva THEN
    UPDATE public.inm_lotes
    SET id_estado_lote=x_lote_disponible,fecha_actualizacion=now()
    WHERE id_lote=x_lote;
    INSERT INTO public.inm_lotes_historial_estado
      (id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario)
    VALUES (x_lote,x_estado_lote,x_lote_disponible,
      left('Rechazo definitivo '||x_venta_codigo||': '||btrim(p_motivo),255),now(),p_actor);
  END IF;

  SELECT p.id_prospecto INTO x_prospecto
  FROM public.ven_ventas_clientes vc
  JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
  JOIN public.crm_prospectos p ON p.id_persona=cl.id_persona
  WHERE vc.id_venta=p_venta AND vc.titular
  ORDER BY p.id_prospecto DESC LIMIT 1;

  IF x_prospecto IS NOT NULL THEN
    SELECT id_tipo_seguimiento INTO x_tipo_seguimiento
    FROM public.cfg_tipos_seguimiento WHERE codigo='OTRO' AND activo;
    IF x_tipo_seguimiento IS NOT NULL THEN
      INSERT INTO public.crm_seguimientos
        (id_prospecto,id_tipo_seguimiento,asunto,detalle,resultado,
         requiere_seguimiento,id_usuario_registro)
      VALUES (x_prospecto,x_tipo_seguimiento,'Venta pendiente rechazada',
        'Venta '||x_venta_codigo||'; motivo: '||btrim(p_motivo),
        'Rechazada',false,p_actor);
    END IF;
  END IF;

  RETURN jsonb_build_object('success',true,'idVenta',p_venta,
    'codigoVenta',x_venta_codigo,'codigoContrato',x_contrato_codigo,
    'estadoVenta','RECHAZADA','estadoContrato','ANULADO',
    'estadoLote',CASE WHEN NOT x_otra_venta AND NOT x_otra_reserva
       THEN 'DISPONIBLE' ELSE 'RESERVADO' END,
    'motivo',btrim(p_motivo),'mensaje','Venta pendiente rechazada.');
EXCEPTION
  WHEN no_data_found OR too_many_rows THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Catalogos incompletos o duplicados.';
END;
$function$;
REVOKE ALL ON FUNCTION public.sp_fin_rechazar_venta_pendiente_v1(bigint,bigint,character varying) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_fin_rechazar_venta_pendiente_v1(bigint,bigint,character varying) TO sgi_backend_user,sigi_app_user;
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
  IF p_estado='ANULADA' THEN
   SELECT r.motivo INTO v_motivo FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r WHERE r.id_venta=p_id;
   IF FOUND THEN v_estado:='RECHAZADA'; END IF;
  ELSIF p_estado IN ('PENDIENTE','CONTRATADA') THEN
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
  SELECT 'venta-rechazada:'||r.id_venta,'Venta rechazada definitivamente',v.codigo||' · Motivo: '||r.motivo,r.fecha,'/ventas'
  FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r JOIN public.ven_ventas v USING(id_venta)
  WHERE r.fecha>=now()-interval '30 days' AND public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
   AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
    OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=v.id_venta AND va.es_principal))
  UNION
  SELECT 'lote-rechazo:'||r.id_venta,'Lote disponible nuevamente','El lote '||l.codigo||' del proyecto '||pr.nombre||' está disponible nuevamente.',r.fecha,'/plano'
  FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r JOIN public.ven_ventas v USING(id_venta) JOIN public.inm_lotes l USING(id_lote)
  JOIN public.cfg_estados_lote e USING(id_estado_lote) JOIN public.inm_proyectos pr USING(id_proyecto)
  WHERE r.fecha>=now()-interval '30 days' AND l.activo AND e.codigo='DISPONIBLE'
   AND EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'lots.view'::varchar),false)
   AND (SELECT max(h.fecha_cambio) FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.id_estado_nuevo=l.id_estado_lote)=r.fecha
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
   'Compra '||(v.value->>'codigoVenta')||': '||
     CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO'
       THEN 'Finanzas rechazó el comprobante. '||
          coalesce(nullif((v.value->>'motivoRechazo'),''),'Revise el expediente.')
       ELSE 'El comprobante fue recibido y no reduce el saldo hasta su aplicación.' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN '/portal/pagos?reintento='||(v.value->>'idVoucher') ELSE '/portal/pagos' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN 'Registrar nuevo comprobante' ELSE 'Ver comprobantes' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 2 ELSE 4 END,
   (v.value->>'fechaRegistro')
  FROM jsonb_array_elements(v_vouchers->'comprobantes') v(value)
  WHERE (v.value->>'estadoVoucher') IN ('PENDIENTE','RECHAZADO')
  AND ((v.value->>'estadoVoucher')='PENDIENTE' OR EXISTS (
   SELECT 1 FROM jsonb_array_elements(v_vouchers->'operaciones') op(value)
   WHERE op.value->>'idVenta'=v.value->>'idVenta' AND (op.value->>'planActivo')::boolean
     AND ((v.value->>'destino'='INICIAL' AND (op.value->>'saldoInicial')::numeric>0)
     OR (v.value->>'destino'='CUOTA' AND EXISTS(SELECT 1 FROM jsonb_array_elements(op.value->'cuotas') c(value)
           WHERE c.value->>'numero'=v.value->>'numeroCuota' AND (c.value->>'saldo')::numeric>0)))
  ))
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
   'titulo',f.titulo,'detalle',f.detalle,'ruta',f.ruta,'accion',f.accion
 ) ORDER BY f.prioridad,f.fecha_evento,f.id),'[]'::jsonb)
 INTO v_items FROM (SELECT * FROM fuentes ORDER BY prioridad,fecha_evento,id LIMIT 100) f;
 RETURN jsonb_build_object('items',v_items,'total',jsonb_array_length(v_items),
   'fechaCorte',v_crono->>'fechaCorte',
   'fuente','CRONOGRAMA_VOUCHERS_DOCUMENTOS_REALES');
END;
$function$;
COMMIT;
