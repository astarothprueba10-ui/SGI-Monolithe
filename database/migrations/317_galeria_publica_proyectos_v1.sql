-- Galerías independientes por proyecto, administradas únicamente desde CMS.
BEGIN;
CREATE SCHEMA IF NOT EXISTS sgi_media_proyecto_privado;
REVOKE ALL ON SCHEMA sgi_media_proyecto_privado FROM PUBLIC,anon,authenticated;
GRANT USAGE ON SCHEMA sgi_media_proyecto_privado TO sigi_cms_user,sigi_app_user;
CREATE TABLE sgi_media_proyecto_privado.imagenes(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_proyecto bigint NOT NULL REFERENCES public.inm_proyectos(id_proyecto),
 categoria text NOT NULL CHECK(categoria IN ('GALERIA','AREA')),
 titulo text NOT NULL CHECK(char_length(titulo) BETWEEN 1 AND 120),
 detalle text NOT NULL DEFAULT '' CHECK(char_length(detalle)<=240),
 tipo text NOT NULL CHECK(tipo IN ('FOTO','RENDER')),
 orden integer NOT NULL CHECK(orden BETWEEN 1 AND 1000),
 datos bytea NOT NULL CHECK(octet_length(datos) BETWEEN 1 AND 1572864),
 actor bigint NOT NULL,
 fecha timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON sgi_media_proyecto_privado.imagenes(id_proyecto,categoria,orden,id);
ALTER TABLE sgi_media_proyecto_privado.imagenes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA sgi_media_proyecto_privado FROM PUBLIC,anon,authenticated;
CREATE FUNCTION sgi_media_proyecto_privado.autorizar(p_actor bigint,p_editar boolean) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'web_content.view'),false)
 OR (p_editar AND (NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'web_content.edit'),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'web_content.publish'),false)))
 THEN RAISE EXCEPTION 'CMS_MEDIA_DENEGADO'; END IF;
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.listar(p_proyecto bigint,p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF p_actor IS NOT NULL THEN PERFORM sgi_media_proyecto_privado.autorizar(p_actor,false); END IF;
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos p LEFT JOIN public.cms_proyectos_visibilidad v USING(id_proyecto)
 WHERE p.id_proyecto=p_proyecto AND p.activo AND (p_actor IS NOT NULL OR v.visible_publico)) THEN RETURN NULL; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'categoria',i.categoria,'titulo',i.titulo,'detalle',i.detalle,'tipo',i.tipo,'orden',i.orden) ORDER BY i.orden,i.id),'[]'::jsonb)
 FROM sgi_media_proyecto_privado.imagenes i WHERE i.id_proyecto=p_proyecto);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.obtener(p_proyecto bigint,p_imagen bigint,p_actor bigint) RETURNS bytea
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF sgi_media_proyecto_privado.listar(p_proyecto,p_actor) IS NULL THEN RETURN NULL; END IF;
 RETURN (SELECT datos FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND id=p_imagen);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.guardar(p_actor bigint,p_proyecto bigint,p_categoria text,p_titulo text,p_detalle text,p_tipo text,p_orden integer,p_datos bytea) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE nuevo bigint;
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=p_proyecto AND activo) THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-media:'||p_proyecto::text,0));
 IF (SELECT count(*) FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND categoria=p_categoria)>=12 THEN RAISE EXCEPTION 'CMS_MEDIA_LIMITE'; END IF;
 INSERT INTO sgi_media_proyecto_privado.imagenes(id_proyecto,categoria,titulo,detalle,tipo,orden,datos,actor)
 VALUES(p_proyecto,p_categoria,p_titulo,p_detalle,p_tipo,p_orden,p_datos,p_actor) RETURNING id INTO nuevo;
 RETURN nuevo;
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.quitar(p_actor bigint,p_proyecto bigint,p_imagen bigint) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 DELETE FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND id=p_imagen;
 RETURN FOUND;
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_media_proyecto_privado FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_media_proyecto_privado.listar(bigint,bigint),sgi_media_proyecto_privado.obtener(bigint,bigint,bigint),sgi_media_proyecto_privado.guardar(bigint,bigint,text,text,text,text,integer,bytea),sgi_media_proyecto_privado.quitar(bigint,bigint,bigint) TO sigi_cms_user,sigi_app_user;
COMMIT;