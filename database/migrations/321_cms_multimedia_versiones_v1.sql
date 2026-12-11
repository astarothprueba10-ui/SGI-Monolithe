-- Biblioteca multimedia: edición, reemplazo, orden, retirada reversible e historial.
BEGIN;
ALTER TABLE sgi_media_proyecto_privado.imagenes ADD COLUMN activo boolean NOT NULL DEFAULT true, ADD COLUMN revision bigint NOT NULL DEFAULT 1 CHECK(revision>0);
CREATE TABLE sgi_media_proyecto_privado.imagenes_historial(
 id_imagen bigint NOT NULL REFERENCES sgi_media_proyecto_privado.imagenes(id),
 revision bigint NOT NULL,
 id_proyecto bigint NOT NULL REFERENCES public.inm_proyectos(id_proyecto),
 categoria text NOT NULL, titulo text NOT NULL, detalle text NOT NULL, tipo text NOT NULL,
 orden integer NOT NULL, datos bytea NOT NULL, activo boolean NOT NULL, actor bigint NOT NULL, fecha timestamptz NOT NULL,
 PRIMARY KEY(id_imagen,revision)
);
ALTER TABLE sgi_media_proyecto_privado.imagenes_historial ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_media_proyecto_privado.imagenes_historial FROM PUBLIC,anon,authenticated,sigi_cms_user,sigi_app_user;
INSERT INTO sgi_media_proyecto_privado.imagenes_historial SELECT id,revision,id_proyecto,categoria,titulo,detalle,tipo,orden,datos,activo,actor,fecha FROM sgi_media_proyecto_privado.imagenes;
CREATE FUNCTION sgi_media_proyecto_privado.auditar_imagen() RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 INSERT INTO sgi_media_proyecto_privado.imagenes_historial(id_imagen,revision,id_proyecto,categoria,titulo,detalle,tipo,orden,datos,activo,actor,fecha)
 VALUES(NEW.id,NEW.revision,NEW.id_proyecto,NEW.categoria,NEW.titulo,NEW.detalle,NEW.tipo,NEW.orden,NEW.datos,NEW.activo,NEW.actor,NEW.fecha);
 RETURN NEW;
END $$;
CREATE TRIGGER tg_cms_media_historial AFTER INSERT OR UPDATE ON sgi_media_proyecto_privado.imagenes FOR EACH ROW EXECUTE FUNCTION sgi_media_proyecto_privado.auditar_imagen();
CREATE OR REPLACE FUNCTION sgi_media_proyecto_privado.listar(p_proyecto bigint,p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF p_actor IS NOT NULL THEN PERFORM sgi_media_proyecto_privado.autorizar(p_actor,false); END IF;
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos p LEFT JOIN public.cms_proyectos_visibilidad v USING(id_proyecto)
 WHERE p.id_proyecto=p_proyecto AND p.activo AND (p_actor IS NOT NULL OR v.visible_publico)) THEN RETURN NULL; END IF;
 RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'categoria',i.categoria,'titulo',i.titulo,'detalle',i.detalle,'tipo',i.tipo,'orden',i.orden,'revision',i.revision) ORDER BY i.orden,i.id),'[]'::jsonb)
 FROM sgi_media_proyecto_privado.imagenes i WHERE i.id_proyecto=p_proyecto AND i.activo);
END $$;
CREATE OR REPLACE FUNCTION sgi_media_proyecto_privado.obtener(p_proyecto bigint,p_imagen bigint,p_actor bigint) RETURNS bytea
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF sgi_media_proyecto_privado.listar(p_proyecto,p_actor) IS NULL THEN RETURN NULL; END IF;
 RETURN (SELECT datos FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND id=p_imagen AND activo);
END $$;
CREATE OR REPLACE FUNCTION sgi_media_proyecto_privado.guardar(p_actor bigint,p_proyecto bigint,p_categoria text,p_titulo text,p_detalle text,p_tipo text,p_orden integer,p_datos bytea) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE nuevo bigint;
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=p_proyecto AND activo) THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-media:'||p_proyecto::text,0));
 IF (SELECT count(*) FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND categoria=p_categoria AND activo)>=12 THEN RAISE EXCEPTION 'CMS_MEDIA_LIMITE'; END IF;
 INSERT INTO sgi_media_proyecto_privado.imagenes(id_proyecto,categoria,titulo,detalle,tipo,orden,datos,actor)
 VALUES(p_proyecto,p_categoria,p_titulo,p_detalle,p_tipo,p_orden,p_datos,p_actor) RETURNING id INTO nuevo;
 RETURN nuevo;
END $$;
CREATE OR REPLACE FUNCTION sgi_media_proyecto_privado.quitar(p_actor bigint,p_proyecto bigint,p_imagen bigint) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-media:'||p_proyecto::text,0));
 UPDATE sgi_media_proyecto_privado.imagenes SET activo=false,revision=revision+1,actor=p_actor,fecha=now() WHERE id_proyecto=p_proyecto AND id=p_imagen AND activo;
 RETURN FOUND;
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.editar_imagen(p_actor bigint,p_proyecto bigint,p_imagen bigint,p_revision bigint,p_categoria text,p_titulo text,p_detalle text,p_tipo text,p_orden integer,p_datos bytea) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE anterior sgi_media_proyecto_privado.imagenes%ROWTYPE;
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=p_proyecto AND activo) THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-media:'||p_proyecto::text,0));
 SELECT * INTO anterior FROM sgi_media_proyecto_privado.imagenes WHERE id=p_imagen AND id_proyecto=p_proyecto AND activo FOR UPDATE;
 IF NOT FOUND OR anterior.revision IS DISTINCT FROM p_revision THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
 IF p_categoria<>anterior.categoria AND (SELECT count(*) FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND categoria=p_categoria AND activo)>=12 THEN RAISE EXCEPTION 'CMS_MEDIA_LIMITE'; END IF;
 UPDATE sgi_media_proyecto_privado.imagenes SET categoria=p_categoria,titulo=p_titulo,detalle=p_detalle,tipo=p_tipo,orden=p_orden,datos=coalesce(p_datos,anterior.datos),revision=revision+1,actor=p_actor,fecha=now() WHERE id=p_imagen AND id_proyecto=p_proyecto;
 RETURN true;
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.estado_galeria(p_proyecto bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF sgi_media_proyecto_privado.listar(p_proyecto,NULL) IS NULL THEN RETURN NULL; END IF;
 RETURN (SELECT coalesce(jsonb_agg(categoria ORDER BY categoria),'[]'::jsonb) FROM (SELECT DISTINCT categoria FROM sgi_media_proyecto_privado.imagenes_historial WHERE id_proyecto=p_proyecto) s);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.versiones_imagen(p_actor bigint,p_proyecto bigint,p_offset integer) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,false);
 IF p_offset<0 OR p_offset>200000 THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(to_jsonb(s) ORDER BY s.fecha DESC,s.id_imagen DESC,s.revision DESC),'[]'::jsonb)
 FROM (SELECT h.id_imagen,h.revision,h.categoria,h.titulo,h.detalle,h.tipo,h.orden,h.activo,h.actor,h.fecha,i.revision AS revision_actual FROM sgi_media_proyecto_privado.imagenes_historial h JOIN sgi_media_proyecto_privado.imagenes i ON i.id=h.id_imagen WHERE h.id_proyecto=p_proyecto ORDER BY h.fecha DESC,h.id_imagen DESC,h.revision DESC LIMIT 30 OFFSET p_offset) s);
END $$;
CREATE FUNCTION sgi_media_proyecto_privado.restaurar_imagen(p_actor bigint,p_proyecto bigint,p_imagen bigint,p_revision bigint,p_actual bigint) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE anterior sgi_media_proyecto_privado.imagenes_historial%ROWTYPE; actual sgi_media_proyecto_privado.imagenes%ROWTYPE;
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=p_proyecto AND activo) THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-media:'||p_proyecto::text,0));
 SELECT * INTO actual FROM sgi_media_proyecto_privado.imagenes WHERE id=p_imagen AND id_proyecto=p_proyecto FOR UPDATE;
 IF NOT FOUND OR actual.revision IS DISTINCT FROM p_actual THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
 SELECT * INTO anterior FROM sgi_media_proyecto_privado.imagenes_historial WHERE id_imagen=p_imagen AND id_proyecto=p_proyecto AND revision=p_revision;
 IF NOT FOUND THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 IF anterior.activo AND (SELECT count(*) FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND categoria=anterior.categoria AND activo AND id<>p_imagen)>=12 THEN RAISE EXCEPTION 'CMS_MEDIA_LIMITE'; END IF;
 UPDATE sgi_media_proyecto_privado.imagenes SET categoria=anterior.categoria,titulo=anterior.titulo,detalle=anterior.detalle,tipo=anterior.tipo,orden=anterior.orden,datos=anterior.datos,activo=anterior.activo,revision=revision+1,actor=p_actor,fecha=now() WHERE id=p_imagen AND id_proyecto=p_proyecto;
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION sgi_media_proyecto_privado.auditar_imagen(),sgi_media_proyecto_privado.editar_imagen(bigint,bigint,bigint,bigint,text,text,text,text,integer,bytea),sgi_media_proyecto_privado.estado_galeria(bigint),sgi_media_proyecto_privado.versiones_imagen(bigint,bigint,integer),sgi_media_proyecto_privado.restaurar_imagen(bigint,bigint,bigint,bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_media_proyecto_privado.editar_imagen(bigint,bigint,bigint,bigint,text,text,text,text,integer,bytea),sgi_media_proyecto_privado.estado_galeria(bigint),sgi_media_proyecto_privado.versiones_imagen(bigint,bigint,integer),sgi_media_proyecto_privado.restaurar_imagen(bigint,bigint,bigint,bigint,bigint) TO sigi_cms_user,sigi_app_user;
COMMIT;
