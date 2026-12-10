\set ON_ERROR_STOP on
-- Base PostgreSQL desechable. No ejecutar en una base operativa.
CREATE ROLE anon NOLOGIN;
CREATE ROLE authenticated NOLOGIN;
CREATE ROLE sigi_cms_user NOLOGIN;
CREATE SCHEMA sgi_finanzas_privado;
CREATE TABLE public.core_personas(id_persona bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,nombres varchar(120) NOT NULL,apellido_paterno varchar(80),apellido_materno varchar(80),activo boolean DEFAULT true);
CREATE TABLE public.cfg_tipos_contacto(id_tipo_contacto integer PRIMARY KEY,codigo varchar,activo boolean DEFAULT true);
CREATE TABLE public.core_personas_contactos(id_persona_contacto bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_persona bigint,id_tipo_contacto integer,valor varchar,principal boolean,verificado boolean,permite_notificaciones boolean,activo boolean DEFAULT true);
CREATE TABLE public.core_personas_documentos(id_persona bigint,activo boolean);
CREATE TABLE public.cfg_estados_prospecto(id_estado_prospecto integer PRIMARY KEY,codigo varchar,nombre varchar,activo boolean DEFAULT true);
CREATE TABLE public.cfg_origenes_prospecto(id_origen_prospecto integer PRIMARY KEY,codigo varchar,nombre varchar,activo boolean DEFAULT true);
CREATE TABLE public.crm_prospectos(id_prospecto bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_persona bigint,id_estado_prospecto int,id_origen_prospecto int,codigo varchar,fecha_registro timestamptz DEFAULT now(),observaciones text,activo boolean DEFAULT true);
CREATE TABLE public.inm_proyectos(id_proyecto bigint PRIMARY KEY,nombre varchar,activo boolean);
CREATE TABLE public.cms_proyectos_visibilidad(id_proyecto bigint PRIMARY KEY,visible_publico boolean);
CREATE TABLE public.crm_prospectos_intereses(id_prospecto_interes bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_prospecto bigint,id_proyecto bigint,comentario text,activo boolean DEFAULT true);
CREATE TABLE public.crm_seguimientos(id_prospecto bigint,fecha_seguimiento timestamptz);
CREATE TABLE public.com_asignaciones_prospecto(id_prospecto_vigente bigint,id_prospecto bigint,id_asesor bigint,fecha_fin date);
CREATE TABLE public.com_asesores(id_asesor bigint PRIMARY KEY,id_persona bigint);
CREATE TABLE public.crm_clientes(id_persona bigint);
CREATE TABLE public.cfg_estados_consulta_web(id_estado_consulta_web integer PRIMARY KEY,codigo varchar,activo boolean DEFAULT true);
CREATE TABLE public.cms_consultas_web(id_consulta_web bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_estado_consulta_web int,id_proyecto bigint,id_prospecto bigint,codigo varchar(40) UNIQUE,nombres varchar,telefono varchar,asunto varchar,mensaje text,acepta_privacidad boolean,utm_source varchar,utm_medium varchar,utm_campaign varchar,referencia_publica text GENERATED ALWAYS AS ('MON-'::text || lpad(id_consulta_web::text,GREATEST(6,length(id_consulta_web::text)),'0')) STORED);
CREATE TABLE public.crm_captaciones(id_captacion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_solicitud uuid UNIQUE,entrada varchar,id_consulta_web bigint UNIQUE,id_persona bigint,id_prospecto bigint,datos jsonb,resultado jsonb,fecha_creacion timestamptz DEFAULT now());
CREATE TABLE public.cfg_estados_usuario(id_estado_usuario integer PRIMARY KEY,codigo varchar);
CREATE TABLE public.seg_usuarios(id_usuario bigint PRIMARY KEY,id_persona bigint,id_estado_usuario int);
CREATE TABLE public.seg_roles(id_rol int PRIMARY KEY,codigo varchar,activo boolean);
CREATE TABLE public.seg_usuarios_roles(id_usuario bigint,id_rol int,activo boolean,fecha_revocacion timestamptz);
CREATE TABLE public.cfg_tipos_notificacion(id_tipo_notificacion int PRIMARY KEY,codigo varchar,activo boolean);
CREATE TABLE public.not_notificaciones(id_notificacion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,id_persona bigint,id_tipo_notificacion int,titulo varchar,mensaje varchar,url_destino varchar,referencia_modulo varchar,referencia_entidad varchar,referencia_id varchar,clave_deduplicacion varchar UNIQUE,fecha_generacion timestamptz DEFAULT now(),activo boolean DEFAULT true);
CREATE FUNCTION public.fn_usuario_tiene_permiso_seguridad(bigint,varchar) RETURNS boolean LANGUAGE sql AS $$SELECT $1=1 AND $2 IN ('crm.view','crm.scope_all','sales.view')$$;
CREATE FUNCTION public.sp_registrar_auditoria(bigint,varchar,varchar,varchar,varchar,varchar,varchar,jsonb) RETURNS void LANGUAGE plpgsql AS $$BEGIN NULL; END$$;
INSERT INTO public.cfg_tipos_contacto VALUES(1,'CELULAR',true);
INSERT INTO public.cfg_estados_prospecto VALUES(1,'NUEVO','Nuevo',true);
INSERT INTO public.cfg_origenes_prospecto VALUES(1,'WEB','Página web',true);
INSERT INTO public.cfg_estados_consulta_web VALUES(1,'NUEVA',true);
INSERT INTO public.inm_proyectos VALUES(1,'Proyecto visible',true),(2,'Proyecto oculto',true);
INSERT INTO public.cms_proyectos_visibilidad VALUES(1,true),(2,false);
INSERT INTO public.cfg_estados_usuario VALUES(1,'ACTIVO');
INSERT INTO public.seg_usuarios VALUES(1,100,1),(2,200,1);
INSERT INTO public.seg_roles VALUES(1,'SUPERVISOR_COMERCIAL',true),(2,'ASESOR',true);
INSERT INTO public.seg_usuarios_roles VALUES(1,1,true,null),(2,2,true,null);
INSERT INTO public.cfg_tipos_notificacion VALUES(1,'GENERAL',true);
GRANT SELECT,INSERT ON public.cms_consultas_web TO anon,authenticated;
CREATE OR REPLACE FUNCTION public.fn_crm33_catalogo(tabla regclass, columna text, codigo text)
 RETURNS integer
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE valor INT;
BEGIN
    EXECUTE format('SELECT %I FROM %s WHERE codigo = $1 AND activo', columna, tabla) INTO valor USING codigo;
    IF valor IS NULL THEN RAISE EXCEPTION 'CATALOGO_INVALIDO|Codigo de catalogo no disponible.'; END IF;
    RETURN valor;
END;
$function$;
CREATE OR REPLACE FUNCTION public.fn_crm33_contacto(persona bigint, codigo text, p_valor text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE tipo INT := public.fn_crm33_catalogo('public.cfg_tipos_contacto', 'id_tipo_contacto', codigo);
BEGIN
    IF EXISTS (SELECT 1 FROM public.core_personas_contactos WHERE id_persona = persona
        AND id_tipo_contacto = tipo AND principal) THEN
        IF NOT EXISTS (SELECT 1 FROM public.core_personas_contactos WHERE id_persona = persona
            AND id_tipo_contacto = tipo AND principal AND activo AND
            CASE WHEN codigo = 'EMAIL' THEN lower(btrim(valor)) ELSE regexp_replace(valor, '[ ()-]', '', 'g') END = p_valor) THEN
            RAISE EXCEPTION 'CONTACTO_NO_COINCIDE|La seleccion requiere revisar el contacto existente.';
        END IF;
        RETURN;
    END IF;
    IF EXISTS (SELECT 1 FROM public.core_personas_contactos WHERE id_persona = persona AND id_tipo_contacto = tipo AND valor = p_valor) THEN
        RAISE EXCEPTION 'CONTACTO_NO_COINCIDE|Revise el contacto secundario o inactivo existente.';
    END IF;
    INSERT INTO public.core_personas_contactos
        (id_persona, id_tipo_contacto, valor, principal, verificado, permite_notificaciones)
    VALUES (persona, tipo, p_valor, TRUE, FALSE, FALSE);
END;
$function$;
CREATE OR REPLACE FUNCTION public.fn_crm33_prospecto(persona bigint, d jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE prospecto BIGINT; origen INT; estado INT;
BEGIN
    SELECT id_prospecto INTO prospecto FROM public.crm_prospectos WHERE id_persona = persona AND activo FOR UPDATE;
    IF prospecto IS NOT NULL THEN RETURN prospecto; END IF;
    IF EXISTS (SELECT 1 FROM public.crm_prospectos WHERE id_persona = persona) THEN
        RAISE EXCEPTION 'PROSPECTO_INACTIVO|Se requiere revisar el prospecto existente.';
    END IF;
    origen := public.fn_crm33_catalogo('public.cfg_origenes_prospecto', 'id_origen_prospecto', d->>'origenCodigo');
    estado := public.fn_crm33_catalogo('public.cfg_estados_prospecto', 'id_estado_prospecto', 'NUEVO');
    prospecto := nextval(pg_get_serial_sequence('public.crm_prospectos', 'id_prospecto'));
    INSERT INTO public.crm_prospectos (id_prospecto, id_persona, id_estado_prospecto, id_origen_prospecto, codigo)
    OVERRIDING SYSTEM VALUE VALUES (prospecto, persona, estado, origen, 'LDN-' || prospecto::TEXT);
    RETURN prospecto;
END;
$function$;
