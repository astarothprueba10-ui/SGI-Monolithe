-- Perfil de contacto autorizado y mesa de ayuda. No modifica el motor financiero.
CREATE SCHEMA IF NOT EXISTS sgi_soporte_privado;
REVOKE ALL ON SCHEMA sgi_soporte_privado FROM PUBLIC,anon,authenticated;
CREATE TABLE IF NOT EXISTS sgi_soporte_privado.perfiles_asesor (
 id_asesor bigint PRIMARY KEY REFERENCES public.com_asesores(id_asesor),
 descripcion text NOT NULL DEFAULT '' CHECK(length(descripcion)<=600),
 foto text CHECK(foto IS NULL OR (length(foto)<=280000 AND foto ~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$')),
 actualizado_por bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 actualizado_en timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS sgi_soporte_privado.tickets (
 id_ticket bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 id_venta bigint REFERENCES public.ven_ventas(id_venta),
 id_peticion uuid NOT NULL,
 categoria text NOT NULL CHECK(categoria IN ('PAGOS','CRONOGRAMA','DOCUMENTOS','LOTE','ACCESO','ERROR','OTRO')),
 asunto text NOT NULL CHECK(length(trim(asunto)) BETWEEN 5 AND 120),
 descripcion text NOT NULL CHECK(length(trim(descripcion)) BETWEEN 20 AND 2000),
 estado text NOT NULL DEFAULT 'ABIERTO' CHECK(estado IN ('ABIERTO','EN_REVISION','RESUELTO')),
 respuesta text CHECK(length(respuesta)<=2000),
 creado_en timestamptz NOT NULL DEFAULT now(),
 actualizado_en timestamptz NOT NULL DEFAULT now(),
 actualizado_por bigint REFERENCES public.seg_usuarios(id_usuario),
 UNIQUE(id_usuario,id_peticion)
);
CREATE INDEX IF NOT EXISTS tickets_usuario_fecha_idx ON sgi_soporte_privado.tickets(id_usuario,creado_en DESC);
CREATE TABLE IF NOT EXISTS sgi_soporte_privado.eventos_ticket (
 id_evento bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_ticket bigint NOT NULL REFERENCES sgi_soporte_privado.tickets(id_ticket),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 estado text NOT NULL,
 respuesta text,
 creado_en timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_soporte_privado.perfiles_asesor ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_soporte_privado.tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_soporte_privado.eventos_ticket ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA sgi_soporte_privado FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION sgi_soporte_privado.validar_gestor(p_actor bigint) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.seg_usuarios u JOIN public.core_personas p USING(id_persona)
 JOIN public.cfg_estados_usuario e USING(id_estado_usuario) JOIN public.seg_usuarios_roles ur USING(id_usuario)
 JOIN public.seg_roles r USING(id_rol) WHERE u.id_usuario=p_actor AND p.activo AND e.activo AND e.permite_acceso
 AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now()) AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
 AND r.codigo IN ('ADMINISTRADOR','GERENCIA')) THEN RAISE EXCEPTION 'PORTAL_ACCESO_DENEGADO|Gestor no autorizado.'; END IF;
END $$;
REVOKE ALL ON FUNCTION sgi_soporte_privado.validar_gestor(bigint) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.sp_portal_asesores_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE propias jsonb; resultado jsonb;
BEGIN
 propias:=public.sp_portal_cliente_lotes_contratos_v1(p_actor);
 SELECT coalesce(jsonb_agg(jsonb_build_object('idVenta',(v->>'idVenta')::bigint,'codigoVenta',v->>'codigoVenta',
 'lote',v->'lote','proyecto',v->'proyecto'->>'nombre','asesor',CASE WHEN a.id_asesor IS NULL THEN NULL ELSE
 jsonb_build_object('nombre',a.nombre_completo,'telefono',nullif(a.telefono,'Sin telefono'),'correo',nullif(a.email,'Sin correo'),
 'foto',f.foto,'descripcion',nullif(trim(f.descripcion),'')) END) ORDER BY (v->>'idVenta')::bigint),'[]'::jsonb)
 INTO resultado FROM jsonb_array_elements(propias->'items') v
 LEFT JOIN LATERAL (SELECT va.id_asesor FROM public.com_ventas_asesores va WHERE va.id_venta=(v->>'idVenta')::bigint AND va.es_principal ORDER BY va.fecha_asignacion DESC,va.id_venta_asesor DESC LIMIT 1) asignado ON true
 LEFT JOIN public.sp_listar_asesores() a ON a.id_asesor=asignado.id_asesor
 LEFT JOIN sgi_soporte_privado.perfiles_asesor f ON f.id_asesor=a.id_asesor;
 RETURN jsonb_build_object('items',resultado);
END $$;
CREATE OR REPLACE FUNCTION public.sp_portal_soporte_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE propias jsonb;
BEGIN
 propias:=public.sp_portal_cliente_lotes_contratos_v1(p_actor);
 RETURN jsonb_build_object('lotes',propias->'items','items',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."creadoEn" DESC,x.id DESC) FROM (
 SELECT t.id_ticket id,'TCK-'||lpad(t.id_ticket::text,6,'0') codigo,t.id_venta "idVenta",v.codigo "codigoVenta",t.categoria,t.asunto,t.descripcion,t.estado,t.respuesta,t.creado_en "creadoEn",t.actualizado_en "actualizadoEn"
 FROM sgi_soporte_privado.tickets t LEFT JOIN public.ven_ventas v ON v.id_venta=t.id_venta WHERE t.id_usuario=p_actor
 ORDER BY t.creado_en DESC,t.id_ticket DESC LIMIT 100) x),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_portal_soporte_crear_v1(p_actor bigint,p_venta bigint,p_peticion uuid,p_categoria text,p_asunto text,p_descripcion text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE propias jsonb; nuevo bigint;
BEGIN
 propias:=public.sp_portal_cliente_lotes_contratos_v1(p_actor);
 IF p_venta IS NOT NULL AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(propias->'items') x WHERE (x->>'idVenta')::bigint=p_venta) THEN RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible.'; END IF;
 IF p_peticion IS NULL OR p_categoria IS NULL OR p_categoria NOT IN ('PAGOS','CRONOGRAMA','DOCUMENTOS','LOTE','ACCESO','ERROR','OTRO') OR p_asunto IS NULL OR length(trim(p_asunto)) NOT BETWEEN 5 AND 120 OR p_descripcion IS NULL OR length(trim(p_descripcion)) NOT BETWEEN 20 AND 2000 THEN RAISE EXCEPTION 'PORTAL_SOPORTE_INVALIDO|Revise su solicitud.'; END IF;
 SELECT id_ticket INTO nuevo FROM sgi_soporte_privado.tickets WHERE id_usuario=p_actor AND id_peticion=p_peticion;
 IF nuevo IS NULL THEN
  INSERT INTO sgi_soporte_privado.tickets(id_usuario,id_venta,id_peticion,categoria,asunto,descripcion)
  VALUES(p_actor,p_venta,p_peticion,p_categoria,trim(p_asunto),trim(p_descripcion))
  ON CONFLICT(id_usuario,id_peticion) DO NOTHING RETURNING id_ticket INTO nuevo;
  IF nuevo IS NOT NULL THEN INSERT INTO sgi_soporte_privado.eventos_ticket(id_ticket,actor,estado) VALUES(nuevo,p_actor,'ABIERTO');
  ELSE SELECT id_ticket INTO nuevo FROM sgi_soporte_privado.tickets WHERE id_usuario=p_actor AND id_peticion=p_peticion; END IF;
 END IF;
 RETURN jsonb_build_object('id',nuevo,'codigo','TCK-'||lpad(nuevo::text,6,'0'));
END $$;
CREATE OR REPLACE FUNCTION public.sp_gestion_soporte_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_soporte_privado.validar_gestor(p_actor);
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."creadoEn" DESC,x.id DESC) FROM (
 SELECT t.id_ticket id,'TCK-'||lpad(t.id_ticket::text,6,'0') codigo,v.codigo "codigoVenta",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) cliente,t.categoria,t.asunto,t.descripcion,t.estado,t.respuesta,t.creado_en "creadoEn",t.actualizado_en "actualizadoEn"
 FROM sgi_soporte_privado.tickets t JOIN public.seg_usuarios u ON u.id_usuario=t.id_usuario JOIN public.core_personas p USING(id_persona) LEFT JOIN public.ven_ventas v ON v.id_venta=t.id_venta
 ORDER BY (t.estado='RESUELTO'),t.creado_en DESC,t.id_ticket DESC LIMIT 200) x),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_gestion_soporte_actualizar_v1(p_actor bigint,p_ticket bigint,p_estado text,p_respuesta text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE anterior text;
BEGIN
 PERFORM sgi_soporte_privado.validar_gestor(p_actor);
 SELECT estado INTO anterior FROM sgi_soporte_privado.tickets WHERE id_ticket=p_ticket FOR UPDATE;
 IF anterior IS NULL OR anterior='RESUELTO' OR p_estado IS NULL OR p_estado NOT IN ('EN_REVISION','RESUELTO') OR length(coalesce(p_respuesta,''))>2000 OR (p_estado='RESUELTO' AND length(trim(coalesce(p_respuesta,'')))<5) THEN RAISE EXCEPTION 'PORTAL_SOPORTE_INVALIDO|Estado o respuesta no válida.'; END IF;
 UPDATE sgi_soporte_privado.tickets SET estado=p_estado,respuesta=coalesce(nullif(trim(p_respuesta),''),respuesta),actualizado_en=now(),actualizado_por=p_actor WHERE id_ticket=p_ticket;
 INSERT INTO sgi_soporte_privado.eventos_ticket(id_ticket,actor,estado,respuesta) VALUES(p_ticket,p_actor,p_estado,nullif(trim(p_respuesta),''));
 RETURN jsonb_build_object('id',p_ticket,'estado',p_estado);
END $$;
CREATE OR REPLACE FUNCTION public.sp_gestion_perfiles_asesor_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_soporte_privado.validar_gestor(p_actor);
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(jsonb_build_object('idAsesor',a.id_asesor,'nombre',a.nombre_completo,'descripcion',coalesce(f.descripcion,''),'foto',f.foto) ORDER BY a.nombre_completo) FROM public.sp_listar_asesores() a LEFT JOIN sgi_soporte_privado.perfiles_asesor f USING(id_asesor)),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_gestion_perfil_asesor_guardar_v1(p_actor bigint,p_asesor bigint,p_descripcion text,p_foto text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_soporte_privado.validar_gestor(p_actor);
 IF NOT EXISTS(SELECT 1 FROM public.sp_listar_asesores() a WHERE a.id_asesor=p_asesor) OR length(coalesce(p_descripcion,''))>600 OR (p_foto IS NOT NULL AND (length(p_foto)>280000 OR p_foto !~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/=]+$')) THEN RAISE EXCEPTION 'PORTAL_SOPORTE_INVALIDO|Perfil inválido.'; END IF;
 INSERT INTO sgi_soporte_privado.perfiles_asesor(id_asesor,descripcion,foto,actualizado_por) VALUES(p_asesor,trim(coalesce(p_descripcion,'')),p_foto,p_actor)
 ON CONFLICT(id_asesor) DO UPDATE SET descripcion=excluded.descripcion,foto=excluded.foto,actualizado_por=p_actor,actualizado_en=now();
 RETURN jsonb_build_object('idAsesor',p_asesor);
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_asesores_v1(bigint),public.sp_portal_soporte_listar_v1(bigint),public.sp_portal_soporte_crear_v1(bigint,bigint,uuid,text,text,text),public.sp_gestion_soporte_listar_v1(bigint),public.sp_gestion_soporte_actualizar_v1(bigint,bigint,text,text),public.sp_gestion_perfiles_asesor_v1(bigint),public.sp_gestion_perfil_asesor_guardar_v1(bigint,bigint,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_asesores_v1(bigint),public.sp_portal_soporte_listar_v1(bigint),public.sp_portal_soporte_crear_v1(bigint,bigint,uuid,text,text,text),public.sp_gestion_soporte_listar_v1(bigint),public.sp_gestion_soporte_actualizar_v1(bigint,bigint,text,text),public.sp_gestion_perfiles_asesor_v1(bigint),public.sp_gestion_perfil_asesor_guardar_v1(bigint,bigint,text,text) TO sigi_app_user,sgi_backend_user,service_role;
