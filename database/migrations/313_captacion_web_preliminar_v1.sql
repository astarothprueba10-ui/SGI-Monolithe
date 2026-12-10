-- 313: Captación web mínima, sin exigir documento, correo ni proyecto.
-- No modifica el registro interno de prospectos ni los registros existentes.
BEGIN;
CREATE SCHEMA IF NOT EXISTS sgi_captacion_privada;
REVOKE ALL ON SCHEMA sgi_captacion_privada FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA sgi_captacion_privada TO sigi_cms_user;

-- El navegador nunca debe poder insertar ni leer datos de otros interesados.
REVOKE ALL ON TABLE public.cms_consultas_web FROM PUBLIC,anon,authenticated;
ALTER TABLE public.cms_consultas_web ENABLE ROW LEVEL SECURITY;

-- Identidad preliminar: el nombre puede no estar desglosado en apellidos.
CREATE OR REPLACE FUNCTION public.sp_listar_prospectos()
 RETURNS TABLE(id_prospecto bigint, codigo character varying, id_persona bigint, nombre_completo text, telefono character varying, email character varying, id_origen integer, origen_codigo character varying, origen_nombre character varying, id_estado integer, estado_codigo character varying, estado_nombre character varying, interes text, puntuacion text, id_asesor bigint, asesor_nombre text, fecha_registro timestamp with time zone, ultimo_contacto text, observaciones text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
    SELECT
        p.id_prospecto,
        p.codigo,
        p.id_persona,
        TRIM(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_completo,
        COALESCE(
            (SELECT c.valor FROM public.core_personas_contactos c WHERE c.id_persona = per.id_persona AND c.activo AND c.id_tipo_contacto IN (SELECT id_tipo_contacto FROM public.cfg_tipos_contacto WHERE codigo IN ('CELULAR','TELEFONO','WHATSAPP') AND activo) ORDER BY c.principal DESC, c.id_persona_contacto DESC LIMIT 1),
            'Sin telefono'
        ) AS telefono,
        COALESCE(
            (SELECT c.valor FROM public.core_personas_contactos c WHERE c.id_persona = per.id_persona AND c.activo AND c.id_tipo_contacto IN (SELECT id_tipo_contacto FROM public.cfg_tipos_contacto WHERE codigo = 'EMAIL' AND activo) ORDER BY c.principal DESC, c.id_persona_contacto DESC LIMIT 1),
            'Sin correo'
        ) AS email,
        p.id_origen_prospecto AS id_origen,
        orig.codigo AS origen_codigo,
        orig.nombre AS origen_nombre,
        p.id_estado_prospecto AS id_estado,
        est.codigo AS estado_codigo,
        est.nombre AS estado_nombre,
        COALESCE(
            (SELECT proy.nombre::TEXT FROM public.crm_prospectos_intereses interes JOIN public.inm_proyectos proy ON proy.id_proyecto = interes.id_proyecto WHERE interes.id_prospecto = p.id_prospecto AND interes.activo = TRUE ORDER BY interes.id_prospecto_interes DESC LIMIT 1),
            'Interes general'
        ) AS interes,
        CASE
            WHEN p.id_estado_prospecto IN (13, 14) THEN 'Alto'
            WHEN p.id_estado_prospecto IN (11, 12) THEN 'Alto'
            WHEN p.id_estado_prospecto IN (9, 10) THEN 'Medio'
            ELSE 'Bajo'
        END AS puntuacion,
        asig.id_asesor,
        COALESCE(
            TRIM(per_ase.nombres || ' ' || per_ase.apellido_paterno),
            'Sin asignar'
        ) AS asesor_nombre,
        p.fecha_registro,
        COALESCE(
            (SELECT TO_CHAR(seg.fecha_seguimiento, 'DD/MM/YYYY HH24:MI') FROM public.crm_seguimientos seg WHERE seg.id_prospecto = p.id_prospecto ORDER BY seg.fecha_seguimiento DESC LIMIT 1),
            'Sin contacto'
        ) AS ultimo_contacto,
        p.observaciones
    FROM public.crm_prospectos p
    JOIN public.core_personas per ON p.id_persona = per.id_persona
    JOIN public.cfg_estados_prospecto est ON p.id_estado_prospecto = est.id_estado_prospecto
    JOIN public.cfg_origenes_prospecto orig ON p.id_origen_prospecto = orig.id_origen_prospecto
    LEFT JOIN public.com_asignaciones_prospecto asig ON p.id_prospecto = asig.id_prospecto_vigente
    LEFT JOIN public.com_asesores ase ON asig.id_asesor = ase.id_asesor
    LEFT JOIN public.core_personas per_ase ON ase.id_persona = per_ase.id_persona
    WHERE p.activo = TRUE AND per.activo = TRUE
    ORDER BY p.id_prospecto DESC;
$function$
;

CREATE INDEX IF NOT EXISTS ix_crm_captacion_web_preliminar_telefono
ON public.crm_captaciones ((datos->>'telefono'),fecha_creacion DESC)
WHERE entrada='WEB' AND datos->>'tipoCaptacion'='WEB_PRELIMINAR_V1';

CREATE OR REPLACE FUNCTION sgi_captacion_privada.registrar_v1(
 p_solicitud uuid,p_nombre text,p_telefono text,p_proyecto bigint,p_autoriza boolean,
 p_source text,p_medium text,p_campaign text,p_content text,p_term text
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO pg_catalog,public,pg_temp
AS $$
DECLARE
 d jsonb; anterior jsonb; v_persona bigint; v_prospecto bigint;
 v_consulta bigint; v_estado integer; v_posible_duplicado boolean;
 v_nuevo boolean:=false;
BEGIN
 IF p_solicitud IS NULL OR p_autoriza IS DISTINCT FROM true
    OR p_nombre IS NULL OR char_length(p_nombre) NOT BETWEEN 2 AND 120
    OR p_nombre !~ '^[[:alpha:]]+([ ]+[[:alpha:]]+)*$'
    OR p_telefono IS NULL OR p_telefono !~ '^9[0-9]{8}$'
    OR char_length(p_source)>100 OR char_length(p_medium)>100
    OR char_length(p_campaign)>150 OR char_length(p_content)>150 OR char_length(p_term)>150
    OR concat_ws('',p_source,p_medium,p_campaign,p_content,p_term) ~ '[[:cntrl:]]'
 THEN RAISE EXCEPTION 'LEAD_INVALIDO|Datos inválidos.'; END IF;

 d:=jsonb_build_object('tipoCaptacion','WEB_PRELIMINAR_V1','nombres',p_nombre,
     'telefono','+51'||p_telefono,'idProyecto',p_proyecto,'origenCodigo','WEB',
     'motivoContacto','Solicitud de información inmobiliaria','consentimientoVersion','web-contacto-v1',
     'autorizaContacto',true,'utmSource',p_source,'utmMedium',p_medium,
     'utmCampaign',p_campaign,'utmContent',p_content,'utmTerm',p_term);

 -- Serialización de reintentos y captaciones del mismo teléfono.
 PERFORM pg_advisory_xact_lock(hashtextextended('captacion-web:solicitud:'||p_solicitud::text,0));
 SELECT datos INTO anterior FROM public.crm_captaciones WHERE id_solicitud=p_solicitud;
 IF FOUND THEN
   IF anterior IS DISTINCT FROM d THEN RAISE EXCEPTION 'LEAD_CONFLICTO|Solicitud incompatible.'; END IF;
   RETURN true;
 END IF;

 IF p_proyecto IS NOT NULL AND NOT EXISTS(
   SELECT 1 FROM public.inm_proyectos p JOIN public.cms_proyectos_visibilidad v USING(id_proyecto)
   WHERE p.id_proyecto=p_proyecto AND p.activo AND v.visible_publico
 ) THEN RAISE EXCEPTION 'LEAD_INVALIDO|Proyecto no disponible.'; END IF;

 PERFORM pg_advisory_xact_lock(hashtextextended('captacion-web:telefono:'||p_telefono,0));
 IF (SELECT count(*) FROM public.crm_captaciones c WHERE c.entrada='WEB'
      AND c.datos->>'tipoCaptacion'='WEB_PRELIMINAR_V1'
      AND c.datos->>'telefono'='+51'||p_telefono
      AND c.fecha_creacion>=now()-interval '1 hour')>=3
 THEN RAISE EXCEPTION 'LEAD_LIMITE|Demasiadas solicitudes.'; END IF;

 -- Reutilizar únicamente una captación preliminar propia, todavía sin identidad
 -- verificada ni avance comercial. Un teléfono no acredita identidad.
 SELECT pro.id_persona,pro.id_prospecto INTO v_persona,v_prospecto
 FROM public.crm_captaciones c
 JOIN public.crm_prospectos pro ON pro.id_prospecto=c.id_prospecto
 JOIN public.core_personas pe ON pe.id_persona=pro.id_persona
 JOIN public.cfg_estados_prospecto e USING(id_estado_prospecto)
 WHERE c.entrada='WEB' AND c.datos->>'tipoCaptacion'='WEB_PRELIMINAR_V1'
   AND c.datos->>'telefono'='+51'||p_telefono
   AND lower(c.datos->>'nombres')=lower(p_nombre)
   AND lower(trim(concat_ws(' ',pe.nombres,pe.apellido_paterno,pe.apellido_materno)))=lower(p_nombre)
   AND pro.activo AND pe.activo AND e.codigo='NUEVO'
   AND NOT EXISTS(SELECT 1 FROM public.core_personas_documentos x WHERE x.id_persona=pe.id_persona AND x.activo)
   AND NOT EXISTS(SELECT 1 FROM public.core_personas_contactos x WHERE x.id_persona=pe.id_persona AND x.activo AND x.verificado)
   AND NOT EXISTS(SELECT 1 FROM public.crm_clientes x WHERE x.id_persona=pe.id_persona)
   AND EXISTS(SELECT 1 FROM public.core_personas_contactos x JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
        WHERE x.id_persona=pe.id_persona AND x.activo AND t.codigo='CELULAR' AND x.valor='+51'||p_telefono)
 ORDER BY c.id_captacion DESC LIMIT 1 FOR UPDATE OF pro;

 IF v_prospecto IS NULL THEN
   SELECT EXISTS(SELECT 1 FROM public.core_personas_contactos c JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
     WHERE c.activo AND t.codigo IN ('CELULAR','TELEFONO','WHATSAPP')
     AND regexp_replace(c.valor,'[^0-9]','','g') IN (p_telefono,'51'||p_telefono)) INTO v_posible_duplicado;
   INSERT INTO public.core_personas(nombres) VALUES(p_nombre) RETURNING id_persona INTO v_persona;
   PERFORM public.fn_crm33_contacto(v_persona,'CELULAR','+51'||p_telefono);
   v_prospecto:=public.fn_crm33_prospecto(v_persona,d);
   UPDATE public.crm_prospectos SET observaciones=
      'Lead web preliminar. Identidad y teléfono pendientes de verificar.'
      ||CASE WHEN v_posible_duplicado THEN ' Posible contacto existente: revisar antes de consolidar identidades.' ELSE '' END
   WHERE id_prospecto=v_prospecto;
   v_nuevo:=true;
 END IF;

 SELECT id_estado_consulta_web INTO STRICT v_estado
 FROM public.cfg_estados_consulta_web WHERE codigo='NUEVA' AND activo;
 INSERT INTO public.cms_consultas_web(id_estado_consulta_web,id_proyecto,id_prospecto,codigo,nombres,telefono,
    asunto,mensaje,acepta_privacidad,utm_source,utm_medium,utm_campaign,referencia_publica)
 VALUES(v_estado,p_proyecto,v_prospecto,'CW-'||replace(p_solicitud::text,'-',''),p_nombre,'+51'||p_telefono,
    'Captación web','Solicitud de información inmobiliaria',true,p_source,p_medium,p_campaign,'web-contacto-v1')
 RETURNING id_consulta_web INTO v_consulta;

 IF p_proyecto IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.crm_prospectos_intereses
        WHERE id_prospecto=v_prospecto AND id_proyecto=p_proyecto AND activo) THEN
   INSERT INTO public.crm_prospectos_intereses(id_prospecto,id_proyecto,comentario)
   VALUES(v_prospecto,p_proyecto,'Interés indicado por la página pública');
 END IF;

 INSERT INTO public.crm_captaciones(id_solicitud,entrada,id_consulta_web,id_persona,id_prospecto,datos,resultado)
 VALUES(p_solicitud,'WEB',v_consulta,v_persona,v_prospecto,d,
   jsonb_build_object('estado','REGISTRADO','idPersona',v_persona,'idProspecto',v_prospecto));
 PERFORM public.sp_registrar_auditoria(NULL,'CRM','REGISTRAR_CAPTACION','crm_prospectos',
    v_prospecto::varchar,'EXITOSO','Captación web preliminar.',jsonb_build_object('idConsultaWeb',v_consulta));

 -- No incluir datos de contacto en la notificación.
 IF v_nuevo THEN
   INSERT INTO public.not_notificaciones(id_persona,id_tipo_notificacion,titulo,mensaje,url_destino,
       referencia_modulo,referencia_entidad,referencia_id,clave_deduplicacion)
   SELECT DISTINCT u.id_persona,t.id_tipo_notificacion,'Nuevo lead web','Nuevo interesado pendiente de asignación en CRM.',
       '/crm','CRM','LEAD_WEB',v_prospecto::text,'lead-web:'||v_prospecto||':'||u.id_persona
   FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
   JOIN public.seg_usuarios_roles ur ON ur.id_usuario=u.id_usuario
   JOIN public.seg_roles r USING(id_rol)
   CROSS JOIN public.cfg_tipos_notificacion t
   WHERE e.codigo='ACTIVO' AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
     AND r.codigo IN ('SUPERVISOR_COMERCIAL','GERENCIA')
     AND t.codigo='GENERAL' AND t.activo
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'crm.view'),false)
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'crm.scope_all'),false)
   ON CONFLICT DO NOTHING;
 END IF;
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION sgi_captacion_privada.registrar_v1(uuid,text,text,bigint,boolean,text,text,text,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_captacion_privada.registrar_v1(uuid,text,text,bigint,boolean,text,text,text,text,text) TO sigi_cms_user;

-- Integrar avisos web en la campana ya existente, sin cambiar los demás eventos.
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
 ), roles_actor AS (
 SELECT r.codigo FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol)
 WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
 ), pagos_portal AS (
 SELECT 'pago-cliente:'||v.id_voucher id,p.id_venta,v.fecha_carga fecha,p.monto,
 CASE WHEN i.id_voucher IS NOT NULL THEN 'Pago de inicial recibido' WHEN c.modalidad_portal='ADELANTO' THEN 'Adelanto de cuotas recibido' ELSE 'Pago de cuota recibido' END titulo,
 CASE WHEN i.id_voucher IS NOT NULL THEN '/finanzas?tab=ingresos&subtab=ventas&venta='||p.id_venta||'&codigo='||ve.codigo ELSE '/finanzas?tab=ingresos&subtab=cuotas&voucher='||v.id_voucher||'&codigo='||v.codigo END ruta_finanzas
 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago) JOIN public.ven_ventas ve USING(id_venta)
 LEFT JOIN LATERAL (SELECT c.id_voucher,c.modalidad_portal,c.id_actor FROM public.pag_cargas_voucher_cuota c WHERE c.id_voucher=v.id_voucher AND c.id_pago=p.id_pago LIMIT 1) c ON true
 LEFT JOIN LATERAL (SELECT i.id_voucher,i.id_actor FROM public.pag_cargas_voucher_inicial_v1 i WHERE i.id_voucher=v.id_voucher AND i.id_pago=p.id_pago LIMIT 1) i ON true
 WHERE v.fecha_carga>=now()-interval '30 days' AND p.id_venta IS NOT NULL
 AND (c.id_voucher IS NOT NULL OR i.id_voucher IS NOT NULL)
 UNION ALL
 SELECT 'prepago-cliente:'||e.id_carga,a.id_venta,e.recibido_en,e.monto_declarado,
 CASE WHEN a.modalidad='LIQUIDACION_TOTAL' THEN 'Liquidación anticipada recibida' ELSE 'Amortización recibida' END,
 '/finanzas?tab=ingresos&subtab=amortizaciones&solicitud='||a.id_solicitud
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud)
 WHERE e.recibido_en>=now()-interval '30 days' AND e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')
 ), avisos(id,titulo,mensaje,fecha,ruta) AS (
  SELECT p.id,p.titulo,ve.codigo||' · S/ '||to_char(p.monto,'FM999999999990.00')||' · Comprobante registrado por el cliente.',p.fecha,
   CASE WHEN EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR'))
        AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN p.ruta_finanzas
        ELSE '/crm?comprador='||tit.codigo END ruta
  FROM pagos_portal p JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
  LEFT JOIN LATERAL (SELECT cl.codigo FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=p.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) tit ON true
  WHERE EXISTS(SELECT 1 FROM actor) AND (
    (EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR')) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false))
    OR (tit.codigo IS NOT NULL AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.view'::varchar),false)
        AND public.fn_crm_puede_consultar_venta_v1(p_actor,p.id_venta)
        AND (EXISTS(SELECT 1 FROM roles_actor WHERE codigo='SUPERVISOR_COMERCIAL')
          OR (EXISTS(SELECT 1 FROM roles_actor WHERE codigo='ASESOR') AND EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=p.id_venta AND va.es_principal))))
  )
  UNION
  SELECT 'voucher-subsanado:'||o.id_observacion,'Comprobante subsanado por cliente',ve.codigo||' · '||v.codigo||' · Nueva revisión financiera pendiente.',o.subsanado_en,
  '/finanzas?tab=ingresos&subtab=cuotas&voucher='||v.id_voucher||'&codigo='||sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_voucher=v.id_voucher) THEN 'CUO' ELSE 'INI' END,v.id_voucher,v.fecha_creacion)
  FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o JOIN public.pag_vouchers v USING(id_voucher) JOIN public.pag_pagos p ON p.id_pago=o.id_pago JOIN public.ven_ventas ve USING(id_venta)
  WHERE o.subsanado_en>=now()-interval '30 days' AND EXISTS(SELECT 1 FROM actor) AND EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR')) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
  UNION
  SELECT 'reserva:'||n.id_notificacion id,n.titulo::text titulo,n.mensaje::text mensaje,n.fecha_generacion fecha,n.url_destino::text ruta
  FROM public.not_notificaciones n JOIN public.cfg_tipos_notificacion t USING(id_tipo_notificacion)
  JOIN actor a ON a.id_persona=n.id_persona
  WHERE n.activo AND n.referencia_modulo='CRM' AND ((t.codigo='RESERVA_VENCIDA' AND n.referencia_entidad='RESERVA') OR (t.codigo='GENERAL' AND n.referencia_entidad='CAMBIO_RESERVA'))
  AND (n.fecha_expiracion IS NULL OR n.fecha_expiracion>now())
  UNION
  SELECT 'lead-web:'||n.id_notificacion,n.titulo::text,n.mensaje::text,n.fecha_generacion,'/crm'
  FROM public.not_notificaciones n JOIN actor a ON a.id_persona=n.id_persona
  JOIN public.crm_prospectos pr ON pr.id_prospecto::text=n.referencia_id
  WHERE n.activo AND n.referencia_modulo='CRM' AND n.referencia_entidad='LEAD_WEB'
    AND n.fecha_generacion>=now()-interval '30 days'
    AND pr.activo AND NOT EXISTS(SELECT 1 FROM public.com_asignaciones_prospecto ap WHERE ap.id_prospecto=pr.id_prospecto AND ap.fecha_fin IS NULL)
    AND EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('SUPERVISOR_COMERCIAL','GERENCIA'))
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.view'::varchar),false)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.scope_all'::varchar),false)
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
  SELECT 'venta-nueva:'||v.id_venta,'Nueva venta por revisar',
     v.codigo||' · '||l.codigo||' · Comprobante pendiente de revisión financiera.',c.fecha,
     '/finanzas?tab=ingresos&subtab=ventas&venta='||v.id_venta||'&codigo='||v.codigo
   FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta)
   JOIN public.inm_lotes l USING(id_lote)
   JOIN LATERAL (
     SELECT max(vc.fecha_carga) fecha FROM public.ven_ventas_comprobantes vc
     WHERE vc.id_venta=v.id_venta AND vc.estado_revision='PENDIENTE'
       AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
                      WHERE s.id_comprobante_resultado=vc.id_comprobante AND s.finalizado_en IS NOT NULL)
   ) c ON c.fecha IS NOT NULL
   WHERE e.codigo='PENDIENTE' AND c.fecha>=now()-interval '30 days'
     AND EXISTS(SELECT 1 FROM actor)
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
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
    v.codigo||' · Comprobante corregido, pendiente de nueva revisión.',s.finalizado_en,'/finanzas?tab=ingresos&subtab=ventas&venta='||v.id_venta||'&codigo='||v.codigo
  FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
  JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_venta e USING(id_estado_venta)
  JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=s.id_comprobante_resultado
  WHERE s.finalizado_en IS NOT NULL AND c.estado_revision='PENDIENTE' AND e.codigo IN ('PENDIENTE','CONTRATADA')
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
    AND EXISTS(SELECT 1 FROM actor)
  UNION
  SELECT 'sep-observada:'||o.id_voucher,'Separación observada',r.codigo||' · Motivo: '||o.motivo,o.fecha,'/ventas?tab=subsanaciones&operacion=SEPARACION-'||r.id_reserva
  FROM sgi_finanzas_privado.separacion_observaciones_v1 o JOIN public.ven_reservas r USING(id_reserva) JOIN public.cfg_estados_reserva er USING(id_estado_reserva) JOIN public.pag_vouchers v USING(id_voucher) JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
  WHERE o.subsanado_en IS NULL AND er.codigo='PENDIENTE' AND r.fecha_vencimiento>now() AND v.activo AND e.codigo='PENDIENTE'
    AND public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,r.id_reserva) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
  UNION
  SELECT 'sep-subsanada:'||o.id_voucher_nuevo,'Subsanación de separación recibida',r.codigo||' · Nuevo comprobante pendiente de revisión.',o.subsanado_en,'/finanzas'
  FROM sgi_finanzas_privado.separacion_observaciones_v1 o JOIN public.ven_reservas r USING(id_reserva) JOIN public.pag_vouchers v ON v.id_voucher=o.id_voucher_nuevo JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
  WHERE o.subsanado_en IS NOT NULL AND v.activo AND e.codigo='PENDIENTE'
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) AND EXISTS(SELECT 1 FROM actor) AND v.id_usuario_carga<>p_actor
  UNION
  SELECT 'sep-grupo-observada:'||v.id_voucher,'Abono de separación observado',r.codigo||' · Motivo: '||coalesce(v.motivo_rechazo,'Consulta el abono.'),v.fecha_validacion,'/ventas?tab=subsanaciones&operacion=SEPARACION-'||rep.id_reserva
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher e USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago) JOIN public.ven_separaciones_grupo_v1 g USING(id_grupo)
  JOIN LATERAL (SELECT min(gl.id_reserva) id_reserva FROM public.ven_separaciones_grupo_lotes_v1 gl WHERE gl.id_grupo=g.id_grupo) rep ON true
  JOIN public.ven_reservas r ON r.id_reserva=rep.id_reserva
  WHERE v.activo AND e.codigo='RECHAZADO' AND g.estado='REQUIERE_REVISION'
    AND public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,r.id_reserva) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
  UNION
  SELECT 'sep-grupo-subsanada:'||v.id_voucher,'Subsanación de abono recibida',r.codigo||' · Nuevo comprobante pendiente de revisión.',v.fecha_carga,'/finanzas'
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher e USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago) JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
  WHERE v.activo AND e.codigo='PENDIENTE' AND v.numero_version>1
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) AND EXISTS(SELECT 1 FROM actor) AND v.id_usuario_carga<>p_actor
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
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated;
COMMIT;
