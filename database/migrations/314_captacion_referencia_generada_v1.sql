-- 314: no insertar en columna generada; consentimiento versionado en crm_captaciones.datos.
BEGIN;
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
    asunto,mensaje,acepta_privacidad,utm_source,utm_medium,utm_campaign)
 VALUES(v_estado,p_proyecto,v_prospecto,'CW-'||replace(p_solicitud::text,'-',''),p_nombre,'+51'||p_telefono,
    'Captación web','Solicitud de información inmobiliaria',true,p_source,p_medium,p_campaign)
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


COMMIT;
