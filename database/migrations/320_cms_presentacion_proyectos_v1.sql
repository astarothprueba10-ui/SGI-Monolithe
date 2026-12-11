-- Presentación comercial: borradores propios, publicación revisada y auditoría.
-- Los datos oficiales de inm_proyectos nunca se modifican.
BEGIN;
CREATE TABLE sgi_media_proyecto_privado.presentacion_borradores(
 id_proyecto bigint NOT NULL REFERENCES public.inm_proyectos(id_proyecto),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 revision_base bigint NOT NULL CHECK(revision_base>=0),
 revision_edicion bigint NOT NULL CHECK(revision_edicion>0),
 contenido jsonb NOT NULL CHECK(jsonb_typeof(contenido)='object'),
 fecha timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_proyecto,actor)
);
CREATE TABLE sgi_media_proyecto_privado.presentacion_historial(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_proyecto bigint NOT NULL REFERENCES public.inm_proyectos(id_proyecto),
 revision bigint NOT NULL CHECK(revision>0),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 anterior jsonb NOT NULL, nuevo jsonb NOT NULL,
 fecha timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id_proyecto,revision)
);
ALTER TABLE sgi_media_proyecto_privado.presentacion_borradores ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_media_proyecto_privado.presentacion_historial ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_media_proyecto_privado.presentacion_borradores,sgi_media_proyecto_privado.presentacion_historial FROM PUBLIC,anon,authenticated,sigi_cms_user,sigi_app_user;
CREATE FUNCTION sgi_media_proyecto_privado.presentacion_permiso(p_actor bigint,p_editar boolean) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,false);
 IF p_editar AND NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'web_content.edit'),false) THEN RAISE EXCEPTION 'CMS_MEDIA_DENEGADO'; END IF;
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.presentacion_actual(p_id bigint) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT jsonb_build_object('nombre',coalesce(c.nombre_comercial,p.nombre),'resumen',coalesce(c.resumen_comercial,''),'descripcion',coalesce(c.descripcion_comercial,p.descripcion,''),'orden',coalesce(c.orden,0),'destacado',coalesce(c.destacado,false))
 FROM public.inm_proyectos p
 LEFT JOIN (public.cms_proyectos c JOIN public.cms_paginas g ON g.id_pagina=c.id_pagina AND g.activo AND g.id_estado_publicacion=(SELECT id_estado_publicacion FROM public.cfg_estados_publicacion WHERE codigo='PUBLICADO')) ON c.id_proyecto=p.id_proyecto AND c.activo
 WHERE p.id_proyecto=p_id AND p.activo
$$;
CREATE FUNCTION sgi_media_proyecto_privado.presentacion_estado(p_actor bigint,p_id bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE actual jsonb; rev bigint;
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,false);
 actual:=sgi_media_proyecto_privado.presentacion_actual(p_id);
 IF actual IS NULL THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 SELECT coalesce(max(revision),0) INTO rev FROM sgi_media_proyecto_privado.presentacion_historial WHERE id_proyecto=p_id;
 RETURN jsonb_build_object('publicado',actual,'revision',rev,'borrador',(SELECT jsonb_build_object('revisionBase',revision_base,'revisionEdicion',revision_edicion,'contenido',contenido) FROM sgi_media_proyecto_privado.presentacion_borradores WHERE id_proyecto=p_id AND actor=p_actor));
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.presentacion_guardar(p_actor bigint,p_id bigint,p_base bigint,p_edicion bigint,p_datos jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE rev bigint; ed bigint; bbase bigint; k text; v text;
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,true);
 IF sgi_media_proyecto_privado.presentacion_actual(p_id) IS NULL THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 IF jsonb_typeof(p_datos) IS DISTINCT FROM 'object' OR NOT (p_datos ?& ARRAY['nombre','resumen','descripcion','orden','destacado']) OR (SELECT count(*) FROM jsonb_object_keys(p_datos))<>5 THEN RAISE EXCEPTION 'CMS_PRESENTACION_INVALIDA'; END IF;
 FOREACH k IN ARRAY ARRAY['nombre','resumen','descripcion'] LOOP
  v:=p_datos->>k;
  IF jsonb_typeof(p_datos->k) IS DISTINCT FROM 'string' OR v ~ '[<>]' OR char_length(v)>(CASE k WHEN 'nombre' THEN 180 WHEN 'resumen' THEN 500 ELSE 10000 END) OR (k='nombre' AND trim(v)='') THEN RAISE EXCEPTION 'CMS_PRESENTACION_INVALIDA'; END IF;
 END LOOP;
 IF jsonb_typeof(p_datos->'orden') IS DISTINCT FROM 'number' OR (p_datos->>'orden') !~ '^[0-9]{1,4}$' OR jsonb_typeof(p_datos->'destacado') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'CMS_PRESENTACION_INVALIDA'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-presentacion:'||p_id::text,0));
 SELECT coalesce(max(revision),0) INTO rev FROM sgi_media_proyecto_privado.presentacion_historial WHERE id_proyecto=p_id;
 SELECT revision_edicion,revision_base INTO ed,bbase FROM sgi_media_proyecto_privado.presentacion_borradores WHERE id_proyecto=p_id AND actor=p_actor;
 IF p_base IS DISTINCT FROM rev OR p_edicion IS DISTINCT FROM coalesce(ed,0) OR (ed IS NOT NULL AND bbase<>rev) THEN RAISE EXCEPTION 'CMS_PRESENTACION_CONFLICTO'; END IF;
 INSERT INTO sgi_media_proyecto_privado.presentacion_borradores(id_proyecto,actor,revision_base,revision_edicion,contenido)
 VALUES(p_id,p_actor,rev,coalesce(ed,0)+1,p_datos)
 ON CONFLICT(id_proyecto,actor) DO UPDATE SET contenido=excluded.contenido,revision_edicion=excluded.revision_edicion,fecha=now();
 RETURN sgi_media_proyecto_privado.presentacion_estado(p_actor,p_id);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.presentacion_descartar(p_actor bigint,p_id bigint,p_edicion bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,true);
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-presentacion:'||p_id::text,0));
 DELETE FROM sgi_media_proyecto_privado.presentacion_borradores WHERE id_proyecto=p_id AND actor=p_actor AND revision_edicion=p_edicion;
 IF NOT FOUND THEN RAISE EXCEPTION 'CMS_PRESENTACION_CONFLICTO'; END IF;
 RETURN sgi_media_proyecto_privado.presentacion_estado(p_actor,p_id);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.presentacion_publicar(p_actor bigint,p_id bigint,p_edicion bigint,p_base bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE actual jsonb; rev bigint; d sgi_media_proyecto_privado.presentacion_borradores%ROWTYPE; pr public.inm_proyectos%ROWTYPE; cp public.cms_proyectos%ROWTYPE; pag bigint; estado integer;
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-presentacion:'||p_id::text,0));
 SELECT * INTO pr FROM public.inm_proyectos WHERE id_proyecto=p_id AND activo;
 IF NOT FOUND THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 actual:=sgi_media_proyecto_privado.presentacion_actual(p_id);
 SELECT coalesce(max(revision),0) INTO rev FROM sgi_media_proyecto_privado.presentacion_historial WHERE id_proyecto=p_id;
 SELECT * INTO d FROM sgi_media_proyecto_privado.presentacion_borradores WHERE id_proyecto=p_id AND actor=p_actor;
 IF NOT FOUND OR d.revision_edicion IS DISTINCT FROM p_edicion OR d.revision_base IS DISTINCT FROM rev OR p_base IS DISTINCT FROM rev THEN RAISE EXCEPTION 'CMS_PRESENTACION_CONFLICTO'; END IF;
 SELECT id_estado_publicacion INTO estado FROM public.cfg_estados_publicacion WHERE codigo='PUBLICADO';
 SELECT * INTO cp FROM public.cms_proyectos WHERE id_proyecto=p_id FOR UPDATE;
 IF FOUND THEN
  IF NOT cp.activo OR NOT EXISTS(SELECT 1 FROM public.cms_paginas WHERE id_pagina=cp.id_pagina AND activo AND id_estado_publicacion=estado) THEN RAISE EXCEPTION 'CMS_PRESENTACION_CONFLICTO'; END IF;
  UPDATE public.cms_proyectos SET nombre_comercial=trim(d.contenido->>'nombre'),resumen_comercial=trim(d.contenido->>'resumen'),descripcion_comercial=trim(d.contenido->>'descripcion'),orden=(d.contenido->>'orden')::integer,destacado=(d.contenido->>'destacado')::boolean,fecha_actualizacion=now() WHERE id_cms_proyecto=cp.id_cms_proyecto;
 ELSE
  INSERT INTO public.cms_paginas(id_estado_publicacion,codigo,slug,titulo,mostrar_menu,fecha_publicacion,id_usuario_registro,id_usuario_publicacion)
  VALUES(estado,'CMS_PROY_'||p_id::text,'/proyectos/'||lower(pr.codigo),pr.nombre,false,now(),p_actor,p_actor) RETURNING id_pagina INTO pag;
  INSERT INTO public.cms_proyectos(id_proyecto,id_pagina,nombre_comercial,resumen_comercial,descripcion_comercial,orden,destacado,id_usuario_registro)
  VALUES(p_id,pag,trim(d.contenido->>'nombre'),trim(d.contenido->>'resumen'),trim(d.contenido->>'descripcion'),(d.contenido->>'orden')::integer,(d.contenido->>'destacado')::boolean,p_actor);
 END IF;
 INSERT INTO sgi_media_proyecto_privado.presentacion_historial(id_proyecto,revision,actor,anterior,nuevo) VALUES(p_id,rev+1,p_actor,actual,sgi_media_proyecto_privado.presentacion_actual(p_id));
 DELETE FROM sgi_media_proyecto_privado.presentacion_borradores WHERE id_proyecto=p_id AND actor=p_actor;
 RETURN sgi_media_proyecto_privado.presentacion_estado(p_actor,p_id);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.presentacion_versiones(p_actor bigint,p_id bigint,p_offset integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,false);
 IF p_offset<0 OR p_offset>200000 THEN RAISE EXCEPTION 'CMS_PRESENTACION_INVALIDA'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(to_jsonb(h) ORDER BY h.revision DESC),'[]'::jsonb) FROM (SELECT revision,actor,anterior,nuevo,fecha FROM sgi_media_proyecto_privado.presentacion_historial WHERE id_proyecto=p_id ORDER BY revision DESC LIMIT 20 OFFSET p_offset) h);
END $$;
REVOKE ALL ON FUNCTION sgi_media_proyecto_privado.presentacion_permiso(bigint,boolean),sgi_media_proyecto_privado.presentacion_actual(bigint),sgi_media_proyecto_privado.presentacion_estado(bigint,bigint),sgi_media_proyecto_privado.presentacion_guardar(bigint,bigint,bigint,bigint,jsonb),sgi_media_proyecto_privado.presentacion_descartar(bigint,bigint,bigint),sgi_media_proyecto_privado.presentacion_publicar(bigint,bigint,bigint,bigint),sgi_media_proyecto_privado.presentacion_versiones(bigint,bigint,integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_media_proyecto_privado.presentacion_estado(bigint,bigint),sgi_media_proyecto_privado.presentacion_guardar(bigint,bigint,bigint,bigint,jsonb),sgi_media_proyecto_privado.presentacion_descartar(bigint,bigint,bigint),sgi_media_proyecto_privado.presentacion_publicar(bigint,bigint,bigint,bigint),sgi_media_proyecto_privado.presentacion_versiones(bigint,bigint,integer) TO sigi_cms_user;
COMMIT;
