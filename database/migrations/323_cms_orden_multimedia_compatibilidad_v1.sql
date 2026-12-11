-- Compatibilidad JDBC local y reordenación atómica de galerías.
BEGIN;
GRANT EXECUTE ON FUNCTION sgi_media_proyecto_privado.presentacion_estado(bigint,bigint),sgi_media_proyecto_privado.presentacion_guardar(bigint,bigint,bigint,bigint,jsonb),sgi_media_proyecto_privado.presentacion_descartar(bigint,bigint,bigint),sgi_media_proyecto_privado.presentacion_publicar(bigint,bigint,bigint,bigint),sgi_media_proyecto_privado.presentacion_versiones(bigint,bigint,integer) TO sigi_app_user;
GRANT EXECUTE ON FUNCTION sgi_media_proyecto_privado.web_activos_publicos(),sgi_media_proyecto_privado.web_activo_estado(bigint,text),sgi_media_proyecto_privado.web_activo_guardar(bigint,text,bigint,bigint,bytea,text,boolean),sgi_media_proyecto_privado.web_activo_descartar(bigint,text,bigint),sgi_media_proyecto_privado.web_activo_publicar(bigint,text,bigint,bigint),sgi_media_proyecto_privado.web_activo_restaurar(bigint,text,bigint,bigint,bigint),sgi_media_proyecto_privado.web_activo_publico(text),sgi_media_proyecto_privado.web_activo_privado(bigint,text) TO sigi_app_user;
CREATE FUNCTION sgi_media_proyecto_privado.reordenar_imagenes(p_actor bigint,p_proyecto bigint,p_categoria text,p_items jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE n integer; total integer; item jsonb; posicion integer:=0;
BEGIN
 PERFORM sgi_media_proyecto_privado.autorizar(p_actor,true);
 IF p_categoria NOT IN ('GALERIA','AREA') OR jsonb_typeof(p_items) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=p_proyecto AND activo) THEN RAISE EXCEPTION 'CMS_MEDIA_PROYECTO'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cms-media:'||p_proyecto::text,0));
 SELECT count(*) INTO total FROM sgi_media_proyecto_privado.imagenes WHERE id_proyecto=p_proyecto AND categoria=p_categoria AND activo;
 n:=jsonb_array_length(p_items);
 IF n<>total OR n<1 OR n>12 THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_items) x WHERE jsonb_typeof(x) IS DISTINCT FROM 'object' OR coalesce(x->>'id','') !~ '^[0-9]{1,18}$' OR coalesce(x->>'revision','') !~ '^[0-9]{1,18}$') THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
 IF (SELECT count(DISTINCT (x->>'id')::bigint) FROM jsonb_array_elements(p_items) x)<>n THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
  posicion:=posicion+1;
  IF NOT EXISTS(SELECT 1 FROM sgi_media_proyecto_privado.imagenes WHERE id=(item->>'id')::bigint AND revision=(item->>'revision')::bigint AND id_proyecto=p_proyecto AND categoria=p_categoria AND activo) THEN RAISE EXCEPTION 'CMS_MEDIA_CONFLICTO'; END IF;
  UPDATE sgi_media_proyecto_privado.imagenes SET orden=posicion,revision=revision+1,actor=p_actor,fecha=now() WHERE id=(item->>'id')::bigint AND id_proyecto=p_proyecto AND orden<>posicion;
 END LOOP;
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION sgi_media_proyecto_privado.reordenar_imagenes(bigint,bigint,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_media_proyecto_privado.reordenar_imagenes(bigint,bigint,text,jsonb) TO sigi_cms_user,sigi_app_user;
COMMIT;
