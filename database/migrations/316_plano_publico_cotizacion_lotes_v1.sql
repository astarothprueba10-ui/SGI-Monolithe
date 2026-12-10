-- 316: Plano público de solo lectura y cotización de lotes con interés CRM.
BEGIN;

CREATE OR REPLACE FUNCTION sgi_captacion_privada.plano_publico_v1(p_proyecto bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER
SET search_path TO pg_catalog,public,pg_temp AS $$
 WITH proyecto AS (
   SELECT p.id_proyecto FROM public.inm_proyectos p
   JOIN public.cms_proyectos_visibilidad v USING(id_proyecto)
   WHERE p.id_proyecto=p_proyecto AND p.activo AND v.visible_publico
 ), lotes AS (
   SELECT l.id_lote,l.codigo,l.numero,l.area_m2,m.codigo manzana,e.id_etapa,
      e.nombre etapa,CASE WHEN el.activo AND el.codigo='DISPONIBLE' AND el.permite_reserva AND el.permite_venta THEN 'DISPONIBLE'
           WHEN el.codigo='RESERVADO' THEN 'RESERVADO' WHEN el.codigo='VENDIDO' THEN 'VENDIDO'
           ELSE 'NO_DISPONIBLE' END estado
   FROM proyecto p JOIN public.inm_lotes l USING(id_proyecto)
   JOIN public.inm_manzanas m ON m.id_manzana=l.id_manzana AND m.id_proyecto=l.id_proyecto
   JOIN public.inm_etapas e ON e.id_etapa=m.id_etapa AND e.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
   WHERE l.activo AND m.activo AND e.activo
 ), planos AS (
   SELECT pl.id_plano_interactivo,pl.id_etapa,coalesce(e.nombre,'Plano general') nombre,
     pl.ancho_referencia,pl.alto_referencia
   FROM proyecto p JOIN public.inm_planos_interactivos pl USING(id_proyecto)
   LEFT JOIN public.inm_etapas e ON e.id_etapa=pl.id_etapa AND e.id_proyecto=p.id_proyecto AND e.activo
   WHERE pl.vigente AND (pl.id_etapa IS NULL OR e.id_etapa IS NOT NULL)
 ), figuras AS (
   SELECT pl.id_plano_interactivo,g.id_lote,g.orden_capa,g.etiqueta_x,g.etiqueta_y,g.rotacion_etiqueta,
     (SELECT jsonb_agg(jsonb_build_object('x',v.pt->'x','y',v.pt->'y') ORDER BY v.ord)
       FROM jsonb_array_elements(g.puntos) WITH ORDINALITY v(pt,ord)
       WHERE jsonb_typeof(v.pt->'x')='number' AND jsonb_typeof(v.pt->'y')='number') puntos
   FROM planos pl JOIN public.inm_lotes_geometrias g USING(id_plano_interactivo)
   JOIN lotes l ON l.id_lote=g.id_lote AND (pl.id_etapa IS NULL OR pl.id_etapa=l.id_etapa)
   WHERE g.id_proyecto=p_proyecto AND g.activo AND g.visible AND jsonb_typeof(g.puntos)='array'
 ), plano_json AS (
   SELECT pl.id_plano_interactivo,pl.id_etapa,jsonb_build_object('idPlano',pl.id_plano_interactivo,
      'nombre',pl.nombre,'ancho',pl.ancho_referencia,'alto',pl.alto_referencia,
      'figuras',jsonb_agg(jsonb_build_object('idLote',f.id_lote,'puntos',f.puntos,
         'etiquetaX',f.etiqueta_x,'etiquetaY',f.etiqueta_y,'rotacion',f.rotacion_etiqueta)
         ORDER BY f.orden_capa,f.id_lote)) valor
   FROM planos pl JOIN figuras f USING(id_plano_interactivo)
   WHERE jsonb_array_length(f.puntos)>=3
   GROUP BY pl.id_plano_interactivo,pl.id_etapa,pl.nombre,pl.ancho_referencia,pl.alto_referencia
 )
 SELECT jsonb_build_object('idProyecto',p.id_proyecto,
   'lotes',coalesce((SELECT jsonb_agg(jsonb_build_object('idLote',id_lote,'codigo',codigo,'numero',numero,
     'manzana',manzana,'etapa',etapa,'areaM2',area_m2,'estado',estado)
     ORDER BY manzana,numero,id_lote) FROM lotes),'[]'::jsonb),
   'planos',coalesce((SELECT jsonb_agg(valor ORDER BY id_etapa NULLS FIRST,id_plano_interactivo) FROM plano_json),'[]'::jsonb))
 FROM proyecto p;
$$;
REVOKE ALL ON FUNCTION sgi_captacion_privada.plano_publico_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_captacion_privada.plano_publico_v1(bigint) TO sigi_cms_user,sigi_app_user;

CREATE OR REPLACE FUNCTION sgi_captacion_privada.registrar_lote_v1(
 p_solicitud uuid,p_nombre text,p_telefono text,p_proyecto bigint,p_autoriza boolean,
 p_source text,p_medium text,p_campaign text,p_content text,p_term text,p_lote bigint
) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO pg_catalog,public,pg_temp
AS $$
DECLARE
 d jsonb; anterior jsonb; v_persona bigint; v_prospecto bigint;
 v_consulta bigint; v_estado integer; v_posible_duplicado boolean;
 v_nuevo boolean:=false; v_codigo_lote text;
BEGIN
 IF p_lote IS NULL OR p_lote<=0 OR p_proyecto IS NULL OR p_proyecto<=0 OR p_solicitud IS NULL OR p_autoriza IS DISTINCT FROM true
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
     'utmCampaign',p_campaign,'utmContent',p_content,'utmTerm',p_term,'idLote',p_lote);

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

 -- Revalidar el lote contra el inventario oficial, nunca confiar en el estado enviado por el cliente.
 SELECT l.codigo INTO v_codigo_lote FROM public.inm_lotes l
 JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
 JOIN public.inm_manzanas m ON m.id_manzana=l.id_manzana AND m.id_proyecto=l.id_proyecto
 JOIN public.inm_etapas e ON e.id_etapa=m.id_etapa AND e.id_proyecto=l.id_proyecto
 WHERE l.id_lote=p_lote AND l.id_proyecto=p_proyecto AND l.activo AND m.activo AND e.activo
   AND el.activo AND el.codigo='DISPONIBLE' AND el.permite_reserva AND el.permite_venta
 FOR SHARE OF l;
 IF NOT FOUND THEN RAISE EXCEPTION 'LEAD_LOTE_NO_DISPONIBLE|El lote ya no está disponible.'; END IF;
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
    'Captación web','Solicitud de cotización del lote '||v_codigo_lote,true,p_source,p_medium,p_campaign)
 RETURNING id_consulta_web INTO v_consulta;

 IF NOT EXISTS(SELECT 1 FROM public.crm_prospectos_intereses
        WHERE id_prospecto=v_prospecto AND id_proyecto=p_proyecto AND id_lote_interes=p_lote AND activo) THEN
   INSERT INTO public.crm_prospectos_intereses(id_prospecto,id_proyecto,id_lote_interes,comentario)
   VALUES(v_prospecto,p_proyecto,p_lote,'Cotización solicitada desde el plano público');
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

REVOKE ALL ON FUNCTION sgi_captacion_privada.registrar_lote_v1(uuid,text,text,bigint,boolean,text,text,text,text,text,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_captacion_privada.registrar_lote_v1(uuid,text,text,bigint,boolean,text,text,text,text,text,bigint) TO sigi_cms_user,sigi_app_user;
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
            (SELECT (proy.nombre || CASE WHEN lote.id_lote IS NOT NULL THEN ' · Lote ' || lote.codigo ELSE '' END)::TEXT FROM public.crm_prospectos_intereses interes JOIN public.inm_proyectos proy ON proy.id_proyecto = interes.id_proyecto LEFT JOIN public.inm_lotes lote ON lote.id_lote=interes.id_lote_interes AND lote.id_proyecto=interes.id_proyecto WHERE interes.id_prospecto = p.id_prospecto AND interes.activo = TRUE ORDER BY interes.id_prospecto_interes DESC LIMIT 1),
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
$function$;
COMMIT;
