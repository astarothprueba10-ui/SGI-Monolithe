-- Activos institucionales reales: archivos privados en borrador y versiones públicas.
BEGIN;
CREATE TABLE sgi_media_proyecto_privado.web_activos_historial(
 slot text NOT NULL CHECK(slot IN ('LOGO','LOGO_CLARO','FAVICON','NOSOTROS_PORTADA','NOSOTROS_EQUIPO','CONTACTO_PORTADA','SEO_IMAGEN')),
 revision bigint NOT NULL CHECK(revision>0),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 datos bytea, mime text, activo boolean NOT NULL, fecha timestamptz NOT NULL DEFAULT now(),
 CHECK((activo AND datos IS NOT NULL AND octet_length(datos) BETWEEN 1 AND 5242880 AND mime IN ('image/jpeg','image/png')) OR (NOT activo AND datos IS NULL AND mime IS NULL)),
 PRIMARY KEY(slot,revision)
);
CREATE TABLE sgi_media_proyecto_privado.web_activos_borradores(
 slot text NOT NULL CHECK(slot IN ('LOGO','LOGO_CLARO','FAVICON','NOSOTROS_PORTADA','NOSOTROS_EQUIPO','CONTACTO_PORTADA','SEO_IMAGEN')),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 revision_base bigint NOT NULL CHECK(revision_base>=0),
 revision_edicion bigint NOT NULL CHECK(revision_edicion>0),
 datos bytea, mime text, activo boolean NOT NULL, fecha timestamptz NOT NULL DEFAULT now(),
 CHECK((activo AND datos IS NOT NULL AND octet_length(datos) BETWEEN 1 AND 5242880 AND mime IN ('image/jpeg','image/png')) OR (NOT activo AND datos IS NULL AND mime IS NULL)),
 PRIMARY KEY(slot,actor)
);
ALTER TABLE sgi_media_proyecto_privado.web_activos_historial ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_media_proyecto_privado.web_activos_borradores ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_media_proyecto_privado.web_activos_historial,sgi_media_proyecto_privado.web_activos_borradores FROM PUBLIC,anon,authenticated,sigi_cms_user,sigi_app_user;
CREATE FUNCTION sgi_media_proyecto_privado.web_activos_publicos() RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT coalesce(jsonb_object_agg(slot,revision),'{}'::jsonb) FROM
 (SELECT DISTINCT ON(slot) slot,revision,activo FROM sgi_media_proyecto_privado.web_activos_historial ORDER BY slot,revision DESC) a WHERE activo
$$;
CREATE FUNCTION sgi_media_proyecto_privado.web_activo_estado(p_actor bigint,p_slot text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,false);
 IF p_slot NOT IN ('LOGO','LOGO_CLARO','FAVICON','NOSOTROS_PORTADA','NOSOTROS_EQUIPO','CONTACTO_PORTADA','SEO_IMAGEN') THEN RAISE EXCEPTION 'CMS_ACTIVO_INVALIDO'; END IF;
 RETURN jsonb_build_object('revision',coalesce((SELECT max(revision) FROM sgi_media_proyecto_privado.web_activos_historial WHERE slot=p_slot),0),
 'publicado',(SELECT activo FROM sgi_media_proyecto_privado.web_activos_historial WHERE slot=p_slot ORDER BY revision DESC LIMIT 1),
 'borrador',(SELECT jsonb_build_object('revisionBase',revision_base,'revisionEdicion',revision_edicion,'activo',activo,'mime',mime) FROM sgi_media_proyecto_privado.web_activos_borradores WHERE slot=p_slot AND actor=p_actor),
 'historial',(SELECT coalesce(jsonb_agg(to_jsonb(h) ORDER BY h.revision DESC),'[]'::jsonb) FROM (SELECT revision,actor,activo,mime,fecha FROM sgi_media_proyecto_privado.web_activos_historial WHERE slot=p_slot ORDER BY revision DESC LIMIT 20) h));
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.web_activo_guardar(p_actor bigint,p_slot text,p_base bigint,p_edicion bigint,p_datos bytea,p_mime text,p_activo boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE rev bigint; ed bigint; bbase bigint;
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,true);
 IF p_slot NOT IN ('LOGO','LOGO_CLARO','FAVICON','NOSOTROS_PORTADA','NOSOTROS_EQUIPO','CONTACTO_PORTADA','SEO_IMAGEN') OR p_activo IS NULL THEN RAISE EXCEPTION 'CMS_ACTIVO_INVALIDO'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-activo:'||p_slot,0));
 SELECT coalesce(max(revision),0) INTO rev FROM sgi_media_proyecto_privado.web_activos_historial WHERE slot=p_slot;
 SELECT revision_edicion,revision_base INTO ed,bbase FROM sgi_media_proyecto_privado.web_activos_borradores WHERE slot=p_slot AND actor=p_actor;
 IF p_base IS DISTINCT FROM rev OR p_edicion IS DISTINCT FROM coalesce(ed,0) OR (ed IS NOT NULL AND bbase<>rev) THEN RAISE EXCEPTION 'CMS_ACTIVO_CONFLICTO'; END IF;
 INSERT INTO sgi_media_proyecto_privado.web_activos_borradores(slot,actor,revision_base,revision_edicion,datos,mime,activo)
 VALUES(p_slot,p_actor,rev,coalesce(ed,0)+1,p_datos,p_mime,p_activo)
 ON CONFLICT(slot,actor) DO UPDATE SET datos=excluded.datos,mime=excluded.mime,activo=excluded.activo,revision_edicion=excluded.revision_edicion,fecha=now();
 RETURN sgi_media_proyecto_privado.web_activo_estado(p_actor,p_slot);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.web_activo_descartar(p_actor bigint,p_slot text,p_edicion bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,true);
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-activo:'||p_slot,0));
 DELETE FROM sgi_media_proyecto_privado.web_activos_borradores WHERE slot=p_slot AND actor=p_actor AND revision_edicion=p_edicion;
 IF NOT FOUND THEN RAISE EXCEPTION 'CMS_ACTIVO_CONFLICTO'; END IF;
 RETURN sgi_media_proyecto_privado.web_activo_estado(p_actor,p_slot);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.web_activo_publicar(p_actor bigint,p_slot text,p_edicion bigint,p_base bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE d sgi_media_proyecto_privado.web_activos_borradores%ROWTYPE; rev bigint;
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-activo:'||p_slot,0));
 SELECT coalesce(max(revision),0) INTO rev FROM sgi_media_proyecto_privado.web_activos_historial WHERE slot=p_slot;
 SELECT * INTO d FROM sgi_media_proyecto_privado.web_activos_borradores WHERE slot=p_slot AND actor=p_actor;
 IF NOT FOUND OR d.revision_edicion IS DISTINCT FROM p_edicion OR d.revision_base IS DISTINCT FROM rev OR p_base IS DISTINCT FROM rev THEN RAISE EXCEPTION 'CMS_ACTIVO_CONFLICTO'; END IF;
 INSERT INTO sgi_media_proyecto_privado.web_activos_historial(slot,revision,actor,datos,mime,activo) VALUES(p_slot,rev+1,p_actor,d.datos,d.mime,d.activo);
 DELETE FROM sgi_media_proyecto_privado.web_activos_borradores WHERE slot=p_slot AND actor=p_actor;
 RETURN sgi_media_proyecto_privado.web_activo_estado(p_actor,p_slot);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.web_activo_restaurar(p_actor bigint,p_slot text,p_rev bigint,p_base bigint,p_edicion bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE h sgi_media_proyecto_privado.web_activos_historial%ROWTYPE;
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,true);
 SELECT * INTO h FROM sgi_media_proyecto_privado.web_activos_historial WHERE slot=p_slot AND revision=p_rev;
 IF NOT FOUND THEN RAISE EXCEPTION 'CMS_ACTIVO_INVALIDO'; END IF;
 RETURN sgi_media_proyecto_privado.web_activo_guardar(p_actor,p_slot,p_base,p_edicion,h.datos,h.mime,h.activo);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.web_activo_publico(p_slot text) RETURNS TABLE(datos bytea,mime text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT h.datos,h.mime FROM (SELECT a.datos,a.mime,a.activo FROM sgi_media_proyecto_privado.web_activos_historial a WHERE a.slot=p_slot ORDER BY a.revision DESC LIMIT 1) h WHERE h.activo
$$;
CREATE FUNCTION sgi_media_proyecto_privado.web_activo_privado(p_actor bigint,p_slot text) RETURNS TABLE(datos bytea,mime text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.presentacion_permiso(p_actor,false);
 RETURN QUERY SELECT b.datos,b.mime FROM sgi_media_proyecto_privado.web_activos_borradores b WHERE b.slot=p_slot AND b.actor=p_actor AND b.activo;
END $$;
REVOKE ALL ON FUNCTION sgi_media_proyecto_privado.web_activos_publicos(),sgi_media_proyecto_privado.web_activo_estado(bigint,text),sgi_media_proyecto_privado.web_activo_guardar(bigint,text,bigint,bigint,bytea,text,boolean),sgi_media_proyecto_privado.web_activo_descartar(bigint,text,bigint),sgi_media_proyecto_privado.web_activo_publicar(bigint,text,bigint,bigint),sgi_media_proyecto_privado.web_activo_restaurar(bigint,text,bigint,bigint,bigint),sgi_media_proyecto_privado.web_activo_publico(text),sgi_media_proyecto_privado.web_activo_privado(bigint,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_media_proyecto_privado.web_activos_publicos(),sgi_media_proyecto_privado.web_activo_estado(bigint,text),sgi_media_proyecto_privado.web_activo_guardar(bigint,text,bigint,bigint,bytea,text,boolean),sgi_media_proyecto_privado.web_activo_descartar(bigint,text,bigint),sgi_media_proyecto_privado.web_activo_publicar(bigint,text,bigint,bigint),sgi_media_proyecto_privado.web_activo_restaurar(bigint,text,bigint,bigint,bigint),sgi_media_proyecto_privado.web_activo_publico(text),sgi_media_proyecto_privado.web_activo_privado(bigint,text) TO sigi_cms_user;
COMMIT;
