BEGIN;
-- Publicación explícita, separada de la aprobación contractual y de la carga.
CREATE TABLE IF NOT EXISTS public.ven_publicacion_portal_auditoria (
 id_evento bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_contrato bigint NOT NULL REFERENCES public.ven_contratos(id_contrato),
 tipo text NOT NULL CHECK(tipo IN ('CONTRATO','ANEXO')),
 id_documento bigint NOT NULL,
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 publicado boolean NOT NULL,
 motivo text NOT NULL CHECK(length(motivo) BETWEEN 5 AND 500),
 fecha timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.ven_publicacion_portal_auditoria ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.ven_publicacion_portal_auditoria FROM PUBLIC,anon,authenticated,sgi_backend_user,sigi_app_user;

CREATE OR REPLACE FUNCTION public.sp_crm_documentos_portal_v1(p_actor bigint,p_contrato bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
DECLARE v_contexto jsonb; v_puede boolean; v_firmado boolean; v_items jsonb;
BEGIN
 v_contexto:=public.sp_crm_listar_anexos_contrato_v1(p_actor,p_contrato);
 v_puede:=coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.edit'::varchar),false)
 AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.contract_scope_all'::varchar),false);
 SELECT c.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE' AND ev.codigo IN ('CONTRATADA','COMPLETADA')
 INTO v_firmado FROM public.ven_contratos c JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
 JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_venta ev USING(id_estado_venta)
 WHERE c.id_contrato=p_contrato;
 WITH archivos AS (
 SELECT 'CONTRATO'::text tipo,a.id_contrato_archivo id,a.nombre_archivo_original nombre,a.numero_version version,a.vigente,a.visible_cliente,a.fecha_publicacion_cliente fecha,a.clave_archivo clave,a.tipo_mime mime,a.tamano_bytes bytes,
 '^contratos/'||p_contrato||'/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}[.]pdf$' patron
 FROM public.ven_contratos_archivos a WHERE a.id_contrato=p_contrato
 UNION ALL
 SELECT 'ANEXO',a.id_anexo,a.nombre_archivo_original,a.numero_version,a.vigente,a.visible_cliente,a.fecha_publicacion_cliente,a.clave_archivo,a.tipo_mime,a.tamano_bytes,
 '^anexos/'||p_contrato||'/'||a.tipo_anexo||'/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}[.]pdf$'
 FROM public.ven_contratos_anexos a WHERE a.id_contrato=p_contrato AND a.tipo_anexo IN ('PLANO_LOTE','MEMORIA_DESCRIPTIVA')
 ), verificados AS (
 SELECT a.*, (a.mime='application/pdf' AND a.bytes BETWEEN 1 AND 10485760 AND a.clave ~ a.patron
 AND EXISTS(SELECT 1 FROM storage.buckets b JOIN storage.objects o ON o.bucket_id=b.id
 WHERE b.id='contratos-firmados-private' AND NOT b.public AND o.name=a.clave AND o.archived_at IS NULL
 AND NOT coalesce(o.is_delete_marker,false) AND o.metadata->>'mimetype'=a.mime AND o.metadata->>'size'=a.bytes::text)) valido FROM archivos a
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('tipo',tipo,'id',id,'nombre',nombre,'version',version,'vigente',vigente,'publicado',visible_cliente,'fechaPublicacion',fecha,'puedePublicar',coalesce(v_puede AND v_firmado AND vigente AND valido,false)) ORDER BY tipo,version DESC,id),'[]'::jsonb)
 INTO v_items FROM verificados;
 RETURN jsonb_build_object('puedeGestionar',v_puede,'contratoFirmado',coalesce(v_firmado,false),'items',v_items);
END $fn$;

CREATE OR REPLACE FUNCTION public.sp_crm_publicar_documento_portal_v1(p_actor bigint,p_contrato bigint,p_tipo text,p_documento bigint,p_publicar boolean,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
DECLARE v_contexto jsonb; v_item jsonb; v_anterior boolean;
BEGIN
 IF p_tipo IS NULL OR p_tipo NOT IN ('CONTRATO','ANEXO') OR p_documento IS NULL OR p_documento<=0 OR p_publicar IS NULL OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 5 AND 500 THEN
 RAISE EXCEPTION 'DATOS_INVALIDOS|Complete los datos y motivo de publicación.'; END IF;
 v_contexto:=public.sp_crm_listar_anexos_contrato_v1(p_actor,p_contrato);
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.edit'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.contract_scope_all'::varchar),false) THEN
 RAISE EXCEPTION 'DENEGADO|Sin permiso de publicación.'; END IF;
 -- Serializa modificaciones de contrato y documento; no altera estados comerciales.
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=(v_contexto->>'idVenta')::bigint FOR UPDATE;
 PERFORM 1 FROM public.ven_contratos WHERE id_contrato=p_contrato FOR UPDATE;
 IF p_tipo='CONTRATO' THEN
 SELECT visible_cliente INTO v_anterior FROM public.ven_contratos_archivos WHERE id_contrato=p_contrato AND id_contrato_archivo=p_documento FOR UPDATE;
 ELSE
 SELECT visible_cliente INTO v_anterior FROM public.ven_contratos_anexos WHERE id_contrato=p_contrato AND id_anexo=p_documento AND tipo_anexo IN ('PLANO_LOTE','MEMORIA_DESCRIPTIVA') FOR UPDATE;
 END IF;
 IF NOT FOUND THEN RAISE EXCEPTION 'DOCUMENTO_NO_EXISTE|Documento no vinculado al contrato.'; END IF;
 SELECT x INTO v_item FROM jsonb_array_elements(public.sp_crm_documentos_portal_v1(p_actor,p_contrato)->'items') x WHERE x->>'tipo'=p_tipo AND (x->>'id')::bigint=p_documento;
 IF p_publicar AND NOT coalesce((v_item->>'puedePublicar')::boolean,false) THEN
 RAISE EXCEPTION 'DOCUMENTO_NO_APTO|Solo PDF vigente, verificado y asociado a contrato firmado.'; END IF;
 IF v_anterior IS NOT DISTINCT FROM p_publicar THEN RETURN jsonb_build_object('publicado',p_publicar,'reutilizado',true); END IF;
 IF p_tipo='CONTRATO' THEN
 UPDATE public.ven_contratos_archivos SET visible_cliente=p_publicar,fecha_publicacion_cliente=CASE WHEN p_publicar THEN now() ELSE NULL END,id_usuario_publicacion=CASE WHEN p_publicar THEN p_actor ELSE NULL END WHERE id_contrato=p_contrato AND id_contrato_archivo=p_documento;
 ELSE
 UPDATE public.ven_contratos_anexos SET visible_cliente=p_publicar,fecha_publicacion_cliente=CASE WHEN p_publicar THEN now() ELSE NULL END,id_usuario_publicacion=CASE WHEN p_publicar THEN p_actor ELSE NULL END WHERE id_contrato=p_contrato AND id_anexo=p_documento;
 END IF;
 INSERT INTO public.ven_publicacion_portal_auditoria(id_contrato,tipo,id_documento,id_actor,publicado,motivo)
 VALUES(p_contrato,p_tipo,p_documento,p_actor,p_publicar,trim(p_motivo));
 RETURN jsonb_build_object('publicado',p_publicar,'reutilizado',false);
END $fn$;
REVOKE ALL ON FUNCTION public.sp_crm_documentos_portal_v1(bigint,bigint) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_crm_publicar_documento_portal_v1(bigint,bigint,text,bigint,boolean,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_documentos_portal_v1(bigint,bigint),public.sp_crm_publicar_documento_portal_v1(bigint,bigint,text,bigint,boolean,text) TO sgi_backend_user,sigi_app_user;
COMMIT;
