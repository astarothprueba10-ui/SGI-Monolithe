-- 277: reemplazo de evidencia observado sin crear nuevos pagos.
BEGIN;
ALTER TABLE sgi_finanzas_privado.voucher_observaciones_portal_v1 ADD COLUMN id_carga_correccion uuid, ADD COLUMN clave_correccion text, ADD COLUMN nombre_correccion text, ADD COLUMN mime_correccion text, ADD COLUMN bytes_correccion bigint, ADD COLUMN expira_correccion timestamptz;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_preparar_evidencia_subsanacion_v1(p_actor bigint,p_voucher bigint,p_nombre text,p_mime text,p_bytes bigint) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE p public.pag_pagos%ROWTYPE; o sgi_finanzas_privado.voucher_observaciones_portal_v1%ROWTYPE; v public.pag_vouchers%ROWTYPE; carga uuid:=gen_random_uuid(); clave text; ext text; metodo text;
BEGIN
 IF p_actor IS NULL OR sgi_finanzas_privado.fn_cliente_origen_voucher_v1(p_voucher) IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'PORTAL_CARGA_NO_AUTORIZADA|Comprobante no autorizado.'; END IF;
 p:=sgi_finanzas_privado.fn_bloquear_voucher_portal_v1(p_voucher);
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p.id_venta);
 SELECT * INTO o FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 WHERE id_voucher=p_voucher AND id_cliente=p_actor AND cerrado_en IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|No existe observación activa.'; END IF;
 SELECT * INTO STRICT v FROM public.pag_vouchers WHERE id_voucher=p_voucher;
 SELECT codigo INTO STRICT metodo FROM public.cfg_metodos_pago WHERE id_metodo_pago=p.id_metodo_pago;
 IF p_nombre IS NULL OR length(btrim(p_nombre)) NOT BETWEEN 1 AND 255 OR p_bytes IS NULL OR p_bytes NOT BETWEEN 1 AND 5242880 OR p_mime IS NULL OR p_mime NOT IN ('application/pdf','image/jpeg','image/png','image/webp') OR (metodo='EFECTIVO' AND p_mime<>'application/pdf') THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Archivo inválido.'; END IF;
 IF v.clave_archivo !~ '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F-]{36}[.](pdf|jpg|png|webp)$' OR EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c JOIN sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a USING(id_carga) WHERE c.id_voucher=p_voucher GROUP BY c.id_carga HAVING count(*)>1) THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Este conjunto de comprobantes requiere revisión individual.'; END IF;
 ext:=CASE p_mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' ELSE 'webp' END;
 clave:=regexp_replace(v.clave_archivo,'[^/]+$','')||carga||'.'||ext;
 UPDATE sgi_finanzas_privado.voucher_observaciones_portal_v1 SET id_carga_correccion=carga,clave_correccion=clave,nombre_correccion=btrim(p_nombre),mime_correccion=p_mime,bytes_correccion=p_bytes,expira_correccion=now()+interval '15 minutes' WHERE id_observacion=o.id_observacion;
 RETURN jsonb_build_object('idCarga',carga,'bucket','vouchers-ventas-private','claveArchivo',clave,'tipoMime',p_mime);
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_subsanar_voucher_v2(p_actor bigint,p_voucher bigint,p_cuenta bigint,p_fecha date,p_referencia varchar,p_carga uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE p public.pag_pagos%ROWTYPE; o sgi_finanzas_privado.voucher_observaciones_portal_v1%ROWTYPE; v public.pag_vouchers%ROWTYPE; metodo text; resultado jsonb;
BEGIN
 IF p_actor IS NULL OR sgi_finanzas_privado.fn_cliente_origen_voucher_v1(p_voucher) IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'PORTAL_CARGA_NO_AUTORIZADA|Comprobante no autorizado.'; END IF;
 p:=sgi_finanzas_privado.fn_bloquear_voucher_portal_v1(p_voucher);
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p.id_venta);
 SELECT * INTO o FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 WHERE id_voucher=p_voucher AND id_cliente=p_actor AND cerrado_en IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|No existe observación activa.'; END IF;
 SELECT * INTO STRICT v FROM public.pag_vouchers WHERE id_voucher=p_voucher;
 SELECT codigo INTO STRICT metodo FROM public.cfg_metodos_pago WHERE id_metodo_pago=p.id_metodo_pago;
 IF metodo='EFECTIVO' AND p_carga IS NULL THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Regenera la declaración de efectivo.'; END IF;
 IF p_carga IS NOT NULL THEN
  IF o.id_carga_correccion IS DISTINCT FROM p_carga OR o.expira_correccion IS NULL OR o.expira_correccion<=now() THEN RAISE EXCEPTION 'PORTAL_CARGA_EXPIRADA|Carga no vigente.'; END IF;
  IF NOT EXISTS(SELECT 1 FROM storage.objects s WHERE s.bucket_id='vouchers-ventas-private' AND s.name=o.clave_correccion AND s.archived_at IS NULL AND NOT s.is_delete_marker AND lower(s.metadata->>'mimetype')=o.mime_correccion AND (s.metadata->>'size')::bigint=o.bytes_correccion) THEN RAISE EXCEPTION 'PORTAL_ARCHIVO_NO_EXISTE|No se encontró la evidencia corregida.'; END IF;
  IF EXISTS(SELECT 1 FROM public.pag_vouchers x WHERE x.clave_archivo=o.clave_correccion) THEN RAISE EXCEPTION 'PORTAL_PAGO_DUPLICADO|Evidencia ya registrada.'; END IF;
 END IF;
 resultado:=sgi_finanzas_privado.sp_portal_subsanar_datos_voucher_v1(p_actor,p_voucher,p_cuenta,p_fecha,p_referencia);
 IF p_carga IS NOT NULL THEN
  UPDATE public.pag_vouchers SET clave_archivo=o.clave_correccion,nombre_archivo_original=o.nombre_correccion,tipo_mime=o.mime_correccion,tamanio_bytes=o.bytes_correccion,hash_sha256=NULL,fecha_actualizacion=now() WHERE id_voucher=p_voucher;
  UPDATE public.pag_cargas_voucher_cuota SET clave_archivo=o.clave_correccion,nombre_archivo=o.nombre_correccion,tipo_mime=o.mime_correccion,tamanio_bytes=o.bytes_correccion WHERE id_voucher=p_voucher AND id_pago=p.id_pago;
  UPDATE public.pag_cargas_voucher_inicial_v1 SET clave_archivo=o.clave_correccion,nombre_archivo=o.nombre_correccion,tipo_mime=o.mime_correccion,tamanio_bytes=o.bytes_correccion WHERE id_voucher=p_voucher AND id_pago=p.id_pago;
  UPDATE sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a SET clave=o.clave_correccion,nombre=o.nombre_correccion,mime=o.mime_correccion,bytes=o.bytes_correccion FROM public.pag_cargas_voucher_cuota c WHERE c.id_carga=a.id_carga AND c.id_voucher=p_voucher AND a.clave=v.clave_archivo;
  UPDATE sgi_finanzas_privado.voucher_observaciones_portal_v1 SET datos_anteriores=datos_anteriores||jsonb_build_object('archivo',jsonb_build_object('clave',v.clave_archivo,'nombre',v.nombre_archivo_original,'mime',v.tipo_mime,'bytes',v.tamanio_bytes,'hash',v.hash_sha256)),datos_nuevos=datos_nuevos||jsonb_build_object('archivo',jsonb_build_object('clave',o.clave_correccion,'nombre',o.nombre_correccion,'mime',o.mime_correccion,'bytes',o.bytes_correccion)) WHERE id_observacion=o.id_observacion;
 END IF;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_portal_preparar_evidencia_subsanacion_v1(bigint,bigint,text,text,bigint),sgi_finanzas_privado.sp_portal_subsanar_voucher_v2(bigint,bigint,bigint,date,varchar,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_portal_preparar_evidencia_subsanacion_v1(bigint,bigint,text,text,bigint),sgi_finanzas_privado.sp_portal_subsanar_voucher_v2(bigint,bigint,bigint,date,varchar,uuid) TO sigi_app_user,sgi_backend_user;
COMMIT;
