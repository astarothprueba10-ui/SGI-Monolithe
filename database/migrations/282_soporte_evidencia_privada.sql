-- Evidencia opcional e inmutable, privada y vinculada al ticket.
CREATE TABLE IF NOT EXISTS sgi_soporte_privado.evidencias_ticket (
 id_ticket bigint PRIMARY KEY REFERENCES sgi_soporte_privado.tickets(id_ticket),
 imagen text NOT NULL CHECK(length(imagen)<=1398130 AND imagen ~ '^data:image/(jpeg|png);base64,[A-Za-z0-9+/=]+$'),
 creado_en timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_soporte_privado.evidencias_ticket ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_soporte_privado.evidencias_ticket FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.sp_portal_soporte_crear_v2(p_actor bigint,p_venta bigint,p_peticion uuid,p_categoria text,p_asunto text,p_descripcion text,p_evidencia text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE propias jsonb; nuevo bigint;
BEGIN
 propias:=public.sp_portal_cliente_lotes_contratos_v1(p_actor);
 IF p_venta IS NOT NULL AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(propias->'items') x WHERE (x->>'idVenta')::bigint=p_venta) THEN RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible.'; END IF;
 IF p_peticion IS NULL OR p_categoria IS NULL OR p_categoria NOT IN ('PAGOS','CRONOGRAMA','DOCUMENTOS','LOTE','ACCESO','ERROR','OTRO') OR p_asunto IS NULL OR length(trim(p_asunto)) NOT BETWEEN 5 AND 120 OR p_descripcion IS NULL OR length(trim(p_descripcion)) NOT BETWEEN 20 AND 2000 THEN RAISE EXCEPTION 'PORTAL_SOPORTE_INVALIDO|Revise su solicitud.'; END IF;
 IF p_evidencia IS NOT NULL AND (length(p_evidencia)>1398130 OR p_evidencia !~ '^data:image/(jpeg|png);base64,[A-Za-z0-9+/=]+$') THEN RAISE EXCEPTION 'PORTAL_SOPORTE_INVALIDO|Imagen inválida.'; END IF;
 SELECT id_ticket INTO nuevo FROM sgi_soporte_privado.tickets WHERE id_usuario=p_actor AND id_peticion=p_peticion;
 IF nuevo IS NULL THEN
  INSERT INTO sgi_soporte_privado.tickets(id_usuario,id_venta,id_peticion,categoria,asunto,descripcion)
  VALUES(p_actor,p_venta,p_peticion,p_categoria,trim(p_asunto),trim(p_descripcion))
  ON CONFLICT(id_usuario,id_peticion) DO NOTHING RETURNING id_ticket INTO nuevo;
  IF nuevo IS NOT NULL THEN INSERT INTO sgi_soporte_privado.eventos_ticket(id_ticket,actor,estado) VALUES(nuevo,p_actor,'ABIERTO'); IF p_evidencia IS NOT NULL THEN INSERT INTO sgi_soporte_privado.evidencias_ticket(id_ticket,imagen) VALUES(nuevo,p_evidencia); END IF;
  ELSE SELECT id_ticket INTO nuevo FROM sgi_soporte_privado.tickets WHERE id_usuario=p_actor AND id_peticion=p_peticion; END IF;
 END IF;
 RETURN jsonb_build_object('id',nuevo,'codigo','TCK-'||lpad(nuevo::text,6,'0'));
END $$;
CREATE OR REPLACE FUNCTION public.sp_portal_soporte_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE propias jsonb;
BEGIN
 propias:=public.sp_portal_cliente_lotes_contratos_v1(p_actor);
 RETURN jsonb_build_object('lotes',propias->'items','items',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."creadoEn" DESC,x.id DESC) FROM (
 SELECT t.id_ticket id,'TCK-'||lpad(t.id_ticket::text,6,'0') codigo,t.id_venta "idVenta",v.codigo "codigoVenta",t.categoria,t.asunto,t.descripcion,t.estado,t.respuesta,EXISTS(SELECT 1 FROM sgi_soporte_privado.evidencias_ticket e WHERE e.id_ticket=t.id_ticket) "tieneEvidencia",t.creado_en "creadoEn",t.actualizado_en "actualizadoEn"
 FROM sgi_soporte_privado.tickets t LEFT JOIN public.ven_ventas v ON v.id_venta=t.id_venta WHERE t.id_usuario=p_actor
 ORDER BY t.creado_en DESC,t.id_ticket DESC LIMIT 100) x),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_gestion_soporte_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_soporte_privado.validar_gestor(p_actor);
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."creadoEn" DESC,x.id DESC) FROM (
 SELECT t.id_ticket id,'TCK-'||lpad(t.id_ticket::text,6,'0') codigo,v.codigo "codigoVenta",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) cliente,t.categoria,t.asunto,t.descripcion,t.estado,t.respuesta,EXISTS(SELECT 1 FROM sgi_soporte_privado.evidencias_ticket e WHERE e.id_ticket=t.id_ticket) "tieneEvidencia",t.creado_en "creadoEn",t.actualizado_en "actualizadoEn"
 FROM sgi_soporte_privado.tickets t JOIN public.seg_usuarios u ON u.id_usuario=t.id_usuario JOIN public.core_personas p USING(id_persona) LEFT JOIN public.ven_ventas v ON v.id_venta=t.id_venta
 ORDER BY (t.estado='RESUELTO'),t.creado_en DESC,t.id_ticket DESC LIMIT 200) x),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_portal_soporte_evidencia_v1(p_actor bigint,p_ticket bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE resultado text;
BEGIN
 PERFORM public.sp_portal_cliente_lotes_contratos_v1(p_actor);
 SELECT e.imagen INTO resultado FROM sgi_soporte_privado.evidencias_ticket e JOIN sgi_soporte_privado.tickets t USING(id_ticket) WHERE t.id_usuario=p_actor AND t.id_ticket=p_ticket;
 IF resultado IS NULL THEN RAISE EXCEPTION 'PORTAL_DOCUMENTO_NO_AUTORIZADO|Evidencia no disponible.'; END IF;
 RETURN jsonb_build_object('imagen',resultado);
END $$;
CREATE OR REPLACE FUNCTION public.sp_gestion_soporte_evidencia_v1(p_actor bigint,p_ticket bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE resultado text;
BEGIN
 PERFORM sgi_soporte_privado.validar_gestor(p_actor);
 SELECT imagen INTO resultado FROM sgi_soporte_privado.evidencias_ticket WHERE id_ticket=p_ticket;
 IF resultado IS NULL THEN RAISE EXCEPTION 'PORTAL_DOCUMENTO_NO_AUTORIZADO|Evidencia no disponible.'; END IF;
 RETURN jsonb_build_object('imagen',resultado);
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_soporte_crear_v2(bigint,bigint,uuid,text,text,text,text),public.sp_portal_soporte_evidencia_v1(bigint,bigint),public.sp_gestion_soporte_evidencia_v1(bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_soporte_crear_v2(bigint,bigint,uuid,text,text,text,text),public.sp_portal_soporte_evidencia_v1(bigint,bigint),public.sp_gestion_soporte_evidencia_v1(bigint,bigint) TO sigi_app_user,sgi_backend_user,service_role;
