-- Eventos persistentes de la operación, no inferidos únicamente de listas transitorias.
BEGIN;
CREATE SCHEMA IF NOT EXISTS sgi_avisos_privado;
REVOKE ALL ON SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated;
CREATE FUNCTION sgi_avisos_privado.persona_activa(p_actor bigint) RETURNS bigint
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT u.id_persona FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE u.id_usuario=p_actor AND e.codigo='ACTIVO'
$$;
CREATE FUNCTION sgi_avisos_privado.rol(p_actor bigint,p_codigos text[]) RETURNS boolean
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol)
 WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo=ANY(p_codigos))
$$;
CREATE FUNCTION sgi_avisos_privado.permiso(p_actor bigint,p_codigo text) RETURNS boolean
 LANGUAGE sql STABLE SET search_path=pg_catalog,pg_temp AS $$
 SELECT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,p_codigo::varchar),false)
$$;
CREATE FUNCTION sgi_avisos_privado.emitir(p_persona bigint,p_modulo text,p_clave text,p_titulo text,p_mensaje text,p_ruta text,p_fecha timestamptz)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF p_persona IS NULL THEN RETURN; END IF;
 INSERT INTO public.not_notificaciones(id_persona,id_tipo_notificacion,titulo,mensaje,url_destino,referencia_modulo,referencia_entidad,referencia_id,clave_deduplicacion,fecha_generacion,fecha_expiracion)
 SELECT p_persona,t.id_tipo_notificacion,left(p_titulo,180),left(p_mensaje,1000),p_ruta,p_modulo,'EVENTO',left(p_clave,80),
  p_modulo||':'||p_clave||':'||p_persona,coalesce(p_fecha,now()),coalesce(p_fecha,now())+interval '90 days'
 FROM public.cfg_tipos_notificacion t WHERE t.codigo='GENERAL' AND t.activo
 ON CONFLICT (clave_deduplicacion) DO NOTHING;
END $$;
CREATE FUNCTION sgi_avisos_privado.retroceso() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE u record; titulo text; mensaje text;
BEGIN
 IF TG_OP='INSERT' AND NEW.estado='PENDIENTE' THEN
  FOR u IN SELECT DISTINCT us.id_persona FROM public.seg_usuarios us
   WHERE sgi_avisos_privado.persona_activa(us.id_usuario) IS NOT NULL
   AND us.id_usuario<>NEW.id_usuario_solicitante
   AND sgi_avisos_privado.rol(us.id_usuario,ARRAY['SUPERVISOR_COMERCIAL','GERENCIA'])
   AND sgi_avisos_privado.permiso(us.id_usuario,'crm.view') AND sgi_avisos_privado.permiso(us.id_usuario,'crm.approve_stage_change')
  LOOP PERFORM sgi_avisos_privado.emitir(u.id_persona,'AVISOS_BACKOFFICE','retroceso:'||NEW.id_solicitud||':PENDIENTE','Nueva solicitud de retroceso','Solicitud #'||NEW.id_solicitud||' pendiente de revisión.','/crm?tab=retrocesos',NEW.fecha_solicitud); END LOOP;
 ELSIF TG_OP='UPDATE' AND OLD.estado IS DISTINCT FROM NEW.estado AND NEW.estado IN ('APROBADA','RECHAZADA') THEN
  titulo:=CASE NEW.estado WHEN 'APROBADA' THEN 'Retroceso aprobado' ELSE 'Retroceso rechazado' END;
  mensaje:='Solicitud #'||NEW.id_solicitud||' · '||coalesce(nullif(NEW.observacion_revision,''),'Consulta el expediente de tu prospecto.');
  FOR u IN SELECT DISTINCT us.id_persona FROM public.seg_usuarios us WHERE (us.id_usuario=NEW.id_usuario_solicitante OR EXISTS(SELECT 1 FROM public.com_asesores a WHERE a.id_asesor=NEW.id_asesor_solicitante AND a.id_persona=us.id_persona)) AND sgi_avisos_privado.persona_activa(us.id_usuario) IS NOT NULL AND sgi_avisos_privado.permiso(us.id_usuario,'crm.view')
  LOOP PERFORM sgi_avisos_privado.emitir(u.id_persona,'AVISOS_BACKOFFICE','retroceso:'||NEW.id_solicitud||':'||NEW.estado,titulo,mensaje,'/crm',NEW.fecha_resolucion); END LOOP;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_avisos_retroceso AFTER INSERT OR UPDATE OF estado ON public.crm_solicitudes_retroceso_etapa FOR EACH ROW EXECUTE FUNCTION sgi_avisos_privado.retroceso();

-- Distribución central: Finanzas recibe nuevas revisiones, el equipo responsable
-- y compradores de la operación reciben la decisión, sin exponer otras carteras.
CREATE FUNCTION sgi_avisos_privado.operacion(p_venta bigint,p_reserva bigint,p_registro bigint,p_clave text,p_estado text,p_titulo text,p_fecha timestamptz)
 RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,pg_temp AS $$
DECLARE u record; cod text; mensaje text;
BEGIN
 SELECT coalesce((SELECT v.codigo FROM public.ven_ventas v WHERE v.id_venta=p_venta),(SELECT r.codigo FROM public.ven_reservas r WHERE r.id_reserva=p_reserva),'Operación financiera') INTO cod;
 mensaje:=cod||' · '||CASE p_estado WHEN 'PENDIENTE' THEN 'Comprobante u operación pendiente de revisión.' WHEN 'APROBADO' THEN 'Finanzas aprobó la revisión. Consulta el estado de la operación.' WHEN 'RECHAZADO' THEN 'Finanzas rechazó la revisión. Consulta el expediente.' ELSE 'Finanzas observó el comprobante. Consulta el expediente.' END;
 FOR u IN SELECT DISTINCT us.id_persona FROM public.seg_usuarios us
  WHERE sgi_avisos_privado.persona_activa(us.id_usuario) IS NOT NULL
   AND CASE WHEN p_estado='PENDIENTE' THEN sgi_avisos_privado.rol(us.id_usuario,ARRAY['FINANZAS']) AND sgi_avisos_privado.permiso(us.id_usuario,'finance.view') AND sgi_avisos_privado.permiso(us.id_usuario,'finance.edit')
   ELSE (
     (sgi_avisos_privado.rol(us.id_usuario,ARRAY['SUPERVISOR_COMERCIAL','GERENCIA']) AND sgi_avisos_privado.permiso(us.id_usuario,'crm.view') AND sgi_avisos_privado.permiso(us.id_usuario,'crm.scope_all') AND (p_venta IS NOT NULL OR p_reserva IS NOT NULL))
     OR (sgi_avisos_privado.rol(us.id_usuario,ARRAY['ASESOR']) AND sgi_avisos_privado.permiso(us.id_usuario,'sales.view') AND (
       us.id_usuario=p_registro OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN public.com_asesores a USING(id_asesor) WHERE va.id_venta=p_venta AND a.id_persona=us.id_persona)
       OR EXISTS(SELECT 1 FROM public.ven_reservas r JOIN public.crm_prospectos pr USING(id_persona) JOIN public.com_asignaciones_prospecto ap USING(id_prospecto) JOIN public.com_asesores a USING(id_asesor) WHERE r.id_reserva=p_reserva AND ap.fecha_fin IS NULL AND a.id_persona=us.id_persona AND public.fn_crm_puede_consultar_prospecto(us.id_usuario,pr.id_prospecto))
     ))
     OR (p_venta IS NULL AND p_reserva IS NULL AND (us.id_usuario=p_registro AND sgi_avisos_privado.permiso(us.id_usuario,'finance.view') OR sgi_avisos_privado.rol(us.id_usuario,ARRAY['GERENCIA']) AND sgi_avisos_privado.permiso(us.id_usuario,'finance.view')))
   ) END
 LOOP
  PERFORM sgi_avisos_privado.emitir(u.id_persona,'AVISOS_BACKOFFICE',p_clave,p_titulo,mensaje,
   CASE WHEN p_estado='PENDIENTE' OR (p_venta IS NULL AND p_reserva IS NULL) THEN '/finanzas' ELSE '/ventas' END,p_fecha);
 END LOOP;
 IF p_estado<>'PENDIENTE' THEN
  FOR u IN SELECT DISTINCT id_persona FROM (
   SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=p_venta
   UNION SELECT r.id_persona FROM public.ven_reservas r WHERE r.id_reserva=p_reserva
  ) clientes WHERE id_persona IS NOT NULL
  LOOP PERFORM sgi_avisos_privado.emitir(u.id_persona,'AVISOS_PORTAL',p_clave,p_titulo,mensaje,'/portal/pagos',p_fecha); END LOOP;
 END IF;
END $$;

CREATE FUNCTION sgi_avisos_privado.voucher() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE p public.pag_pagos%ROWTYPE; estado text; tipo text;
BEGIN
 IF TG_OP='UPDATE' AND OLD.id_estado_voucher IS NOT DISTINCT FROM NEW.id_estado_voucher THEN RETURN NEW; END IF;
 SELECT codigo INTO estado FROM public.cfg_estados_voucher WHERE id_estado_voucher=NEW.id_estado_voucher;
 IF estado NOT IN ('PENDIENTE','APROBADO','RECHAZADO') OR NOT NEW.activo THEN RETURN NEW; END IF;
 SELECT * INTO p FROM public.pag_pagos WHERE id_pago=NEW.id_pago;
 IF NOT FOUND OR (p.id_venta IS NULL AND p.id_reserva IS NULL) THEN RETURN NEW; END IF;
 tipo:=CASE WHEN p.id_reserva IS NOT NULL THEN 'Separación' ELSE 'Pago de venta' END;
 PERFORM sgi_avisos_privado.operacion(p.id_venta,p.id_reserva,p.id_usuario_registro,'voucher:'||NEW.id_voucher||':'||estado,estado,
  tipo||CASE estado WHEN 'PENDIENTE' THEN ' por revisar' WHEN 'APROBADO' THEN ' · comprobante aprobado' ELSE ' · comprobante rechazado' END,
  CASE WHEN estado='PENDIENTE' THEN NEW.fecha_carga ELSE coalesce(NEW.fecha_validacion,now()) END);
 RETURN NEW;
END $$;
CREATE TRIGGER trg_avisos_voucher AFTER INSERT OR UPDATE OF id_estado_voucher ON public.pag_vouchers FOR EACH ROW EXECUTE FUNCTION sgi_avisos_privado.voucher();

CREATE FUNCTION sgi_avisos_privado.comprobante_venta() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE estado text; actor bigint;
BEGIN
 IF TG_OP='UPDATE' AND OLD.estado_revision IS NOT DISTINCT FROM NEW.estado_revision THEN RETURN NEW; END IF;
 estado:=NEW.estado_revision;
 IF estado NOT IN ('PENDIENTE','APROBADO','RECHAZADO','OBSERVADO') THEN RETURN NEW; END IF;
 SELECT v.id_usuario_registro INTO actor FROM public.ven_ventas v WHERE v.id_venta=NEW.id_venta;
 PERFORM sgi_avisos_privado.operacion(NEW.id_venta,NULL,actor,'comprobante:'||NEW.id_comprobante||':'||estado,estado,
  CASE estado WHEN 'PENDIENTE' THEN 'Nueva venta por revisar' WHEN 'APROBADO' THEN 'Comprobante de venta aprobado' WHEN 'RECHAZADO' THEN 'Comprobante de venta rechazado' ELSE 'Comprobante de venta observado' END,
  CASE WHEN estado='PENDIENTE' THEN NEW.fecha_carga ELSE now() END);
 RETURN NEW;
END $$;
CREATE TRIGGER trg_avisos_comprobante_venta AFTER INSERT OR UPDATE OF estado_revision ON public.ven_ventas_comprobantes FOR EACH ROW EXECUTE FUNCTION sgi_avisos_privado.comprobante_venta();

CREATE FUNCTION sgi_avisos_privado.movimiento() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE estado text;
BEGIN
 IF NEW.id_pago IS NOT NULL THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND OLD.id_estado_movimiento_financiero IS NOT DISTINCT FROM NEW.id_estado_movimiento_financiero THEN RETURN NEW; END IF;
 SELECT CASE codigo WHEN 'CONFIRMADO' THEN 'APROBADO' WHEN 'ANULADO' THEN 'RECHAZADO' ELSE codigo END INTO estado FROM public.cfg_estados_movimiento_financiero WHERE id_estado_movimiento_financiero=NEW.id_estado_movimiento_financiero;
 IF estado IN ('PENDIENTE','APROBADO','RECHAZADO') THEN
 PERFORM sgi_avisos_privado.operacion(NULL,NULL,NEW.id_usuario_registro,'movimiento:'||NEW.id_movimiento||':'||estado,estado,
  CASE estado WHEN 'PENDIENTE' THEN 'Movimiento financiero por revisar' WHEN 'APROBADO' THEN 'Movimiento financiero confirmado' ELSE 'Movimiento financiero anulado' END,now());
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_avisos_movimiento AFTER INSERT OR UPDATE OF id_estado_movimiento_financiero ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_avisos_privado.movimiento();

-- Observaciones con evidencia y decisión ya registrada, no las preparaciones de carga.
CREATE FUNCTION sgi_avisos_privado.observacion() RETURNS trigger
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE venta bigint; reserva bigint; actor bigint; clave text; momento timestamptz;
BEGIN
 IF TG_TABLE_NAME='venta_observaciones_v1' THEN
  IF NEW.observado_en IS NULL THEN RETURN NEW; END IF;
  IF TG_OP='UPDATE' AND OLD.observado_en IS NOT DISTINCT FROM NEW.observado_en THEN RETURN NEW; END IF;
  venta:=NEW.id_venta;clave:='observacion-venta:'||NEW.id_observacion;momento:=NEW.observado_en;
 ELSIF TG_TABLE_NAME='separacion_observaciones_v1' THEN
  reserva:=NEW.id_reserva;clave:='observacion-sep:'||NEW.id_voucher;momento:=NEW.fecha;
 ELSE
  SELECT p.id_venta,p.id_reserva INTO venta,reserva FROM public.pag_pagos p WHERE p.id_pago=NEW.id_pago;
  clave:='observacion-voucher:'||NEW.id_observacion;momento:=NEW.observado_en;
 END IF;
 SELECT coalesce((SELECT id_usuario_registro FROM public.ven_ventas WHERE id_venta=venta),(SELECT id_usuario_registro FROM public.ven_reservas WHERE id_reserva=reserva)) INTO actor;
 PERFORM sgi_avisos_privado.operacion(venta,reserva,actor,clave,'OBSERVADO','Comprobante observado por Finanzas',momento);
 RETURN NEW;
END $$;
CREATE TRIGGER trg_avisos_venta_observada AFTER INSERT OR UPDATE OF observado_en ON sgi_finanzas_privado.venta_observaciones_v1 FOR EACH ROW EXECUTE FUNCTION sgi_avisos_privado.observacion();
CREATE TRIGGER trg_avisos_sep_observada AFTER INSERT ON sgi_finanzas_privado.separacion_observaciones_v1 FOR EACH ROW EXECUTE FUNCTION sgi_avisos_privado.observacion();
CREATE TRIGGER trg_avisos_voucher_observado AFTER INSERT ON sgi_finanzas_privado.voucher_observaciones_portal_v1 FOR EACH ROW EXECUTE FUNCTION sgi_avisos_privado.observacion();

-- Conserva la consulta anterior y su autorización, suma únicamente eventos del actor.
ALTER FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) RENAME TO sp_crm_avisos_comerciales_legado_v1;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_crm_avisos_comerciales_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE persona bigint:=sgi_avisos_privado.persona_activa(p_actor); legado jsonb:='[]'; eventos jsonb;
BEGIN
 IF persona IS NULL OR NOT (sgi_avisos_privado.permiso(p_actor,'crm.view') OR sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'finance.view') OR sgi_avisos_privado.permiso(p_actor,'financing.view') OR sgi_avisos_privado.permiso(p_actor,'advisors.view') OR sgi_avisos_privado.permiso(p_actor,'annulments.view')) THEN RAISE EXCEPTION 'DENEGADO|Sin acceso a avisos.'; END IF;
 IF sgi_avisos_privado.permiso(p_actor,'sales.view') OR (sgi_avisos_privado.permiso(p_actor,'finance.view') AND sgi_avisos_privado.permiso(p_actor,'finance.edit')) THEN legado:=public.sp_crm_avisos_comerciales_legado_v1(p_actor)->'items'; END IF;
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fecha' DESC,x->>'id'),'[]') INTO eventos FROM (
  SELECT jsonb_build_object('id',CASE
    WHEN n.referencia_id ~ '^voucher:[0-9]+:PENDIENTE$' THEN 'pago-cliente:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id ~ '^voucher:[0-9]+:RECHAZADO$' THEN 'cuota-rechazada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-venta:%' THEN 'venta-observada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-sep:%' THEN 'sep-observada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id ~ '^comprobante:[0-9]+:PENDIENTE$' THEN coalesce((SELECT 'venta-nueva:'||c.id_venta FROM public.ven_ventas_comprobantes c WHERE c.id_comprobante=split_part(n.referencia_id,':',2)::bigint),'evento:'||n.id_notificacion)
    ELSE 'evento:'||n.id_notificacion END,'titulo',n.titulo,'mensaje',n.mensaje,'fecha',n.fecha_generacion,'ruta',n.url_destino) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_BACKOFFICE' AND n.activo AND n.fecha_expiracion>now()
   AND CASE WHEN n.url_destino='/finanzas' THEN sgi_avisos_privado.permiso(p_actor,'finance.view') WHEN n.url_destino='/crm?tab=retrocesos' THEN sgi_avisos_privado.permiso(p_actor,'crm.approve_stage_change') AND sgi_avisos_privado.permiso(p_actor,'crm.view') WHEN n.url_destino='/crm' THEN sgi_avisos_privado.permiso(p_actor,'crm.view') ELSE sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'crm.scope_all') END
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 500
 ) q;
 -- Preferir ruta contextual del aviso legado cuando coincide su identidad.
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fecha' DESC,x->>'id'),'[]') INTO eventos
 FROM (SELECT DISTINCT ON (j.x->>'id') j.x FROM jsonb_array_elements(coalesce(legado,'[]')||eventos) WITH ORDINALITY j(x,orden)
 ORDER BY j.x->>'id',j.orden) q;
 RETURN jsonb_build_object('items',eventos);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- El portal mantiene sus controles de titularidad; los nuevos avisos solo pertenecen a la persona autenticada.
ALTER FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RENAME TO sp_portal_cliente_alertas_legado_v1;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE base jsonb; persona bigint; items jsonb;
BEGIN
 base:=public.sp_portal_cliente_alertas_legado_v1(p_actor);
 persona:=sgi_avisos_privado.persona_activa(p_actor);
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items FROM (
  SELECT jsonb_build_object('id',CASE WHEN n.referencia_id ~ '^voucher:[0-9]+:RECHAZADO$' THEN 'VOUCHER:'||split_part(n.referencia_id,':',2) WHEN n.referencia_id LIKE 'observacion-voucher:%' THEN 'VOUCHER_OBSERVACION:'||split_part(n.referencia_id,':',2) ELSE 'EVENTO:'||n.id_notificacion END,'tipo',CASE WHEN n.referencia_id ~ '^voucher:[0-9]+:RECHAZADO$' THEN 'VOUCHER_RECHAZADO' WHEN n.referencia_id LIKE 'observacion-voucher:%' THEN 'VOUCHER_PENDIENTE' ELSE 'EVENTO_FINANCIERO' END,'nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items
 FROM (SELECT DISTINCT ON (j.x->>'id',j.x->>'tipo') j.x FROM jsonb_array_elements(coalesce(base->'items','[]')||items) WITH ORDINALITY j(x,orden)
 ORDER BY j.x->>'id',j.x->>'tipo',j.orden) q;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'pago-cliente:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id ~ '^voucher:[0-9]+:RECHAZADO,'mensaje',n.mensaje,'fecha',n.fecha_generacion,'ruta',n.url_destino) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_BACKOFFICE' AND n.activo AND n.fecha_expiracion>now()
   AND CASE WHEN n.url_destino='/finanzas' THEN sgi_avisos_privado.permiso(p_actor,'finance.view') WHEN n.url_destino='/crm?tab=retrocesos' THEN sgi_avisos_privado.permiso(p_actor,'crm.approve_stage_change') AND sgi_avisos_privado.permiso(p_actor,'crm.view') WHEN n.url_destino='/crm' THEN sgi_avisos_privado.permiso(p_actor,'crm.view') ELSE sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'crm.scope_all') END
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 500
 ) q;
 RETURN jsonb_build_object('items',legado||eventos);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- El portal mantiene sus controles de titularidad; los nuevos avisos solo pertenecen a la persona autenticada.
ALTER FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RENAME TO sp_portal_cliente_alertas_legado_v1;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE base jsonb; persona bigint; items jsonb;
BEGIN
 base:=public.sp_portal_cliente_alertas_legado_v1(p_actor);
 persona:=sgi_avisos_privado.persona_activa(p_actor);
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items FROM (
  SELECT jsonb_build_object('id','EVENTO:'||n.id_notificacion,'tipo','EVENTO_FINANCIERO','nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'cuota-rechazada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-venta:%' THEN 'venta-observada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-sep:%' THEN 'sep-observada:'||split_part(n.referencia_id,':',2)
    ELSE 'evento:'||n.id_notificacion END,'titulo',n.titulo,'mensaje',n.mensaje,'fecha',n.fecha_generacion,'ruta',n.url_destino) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_BACKOFFICE' AND n.activo AND n.fecha_expiracion>now()
   AND CASE WHEN n.url_destino='/finanzas' THEN sgi_avisos_privado.permiso(p_actor,'finance.view') WHEN n.url_destino='/crm?tab=retrocesos' THEN sgi_avisos_privado.permiso(p_actor,'crm.approve_stage_change') AND sgi_avisos_privado.permiso(p_actor,'crm.view') WHEN n.url_destino='/crm' THEN sgi_avisos_privado.permiso(p_actor,'crm.view') ELSE sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'crm.scope_all') END
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 500
 ) q;
 RETURN jsonb_build_object('items',legado||eventos);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- El portal mantiene sus controles de titularidad; los nuevos avisos solo pertenecen a la persona autenticada.
ALTER FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RENAME TO sp_portal_cliente_alertas_legado_v1;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE base jsonb; persona bigint; items jsonb;
BEGIN
 base:=public.sp_portal_cliente_alertas_legado_v1(p_actor);
 persona:=sgi_avisos_privado.persona_activa(p_actor);
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items FROM (
  SELECT jsonb_build_object('id','EVENTO:'||n.id_notificacion,'tipo','EVENTO_FINANCIERO','nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'VOUCHER:'||split_part(n.referencia_id,':',2) WHEN n.referencia_id LIKE 'observacion-voucher:%' THEN 'VOUCHER_OBSERVACION:'||split_part(n.referencia_id,':',2) ELSE 'EVENTO:'||n.id_notificacion END,'tipo',CASE WHEN n.referencia_id ~ '^voucher:[0-9]+:RECHAZADO,'titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'pago-cliente:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id ~ '^voucher:[0-9]+:RECHAZADO,'mensaje',n.mensaje,'fecha',n.fecha_generacion,'ruta',n.url_destino) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_BACKOFFICE' AND n.activo AND n.fecha_expiracion>now()
   AND CASE WHEN n.url_destino='/finanzas' THEN sgi_avisos_privado.permiso(p_actor,'finance.view') WHEN n.url_destino='/crm?tab=retrocesos' THEN sgi_avisos_privado.permiso(p_actor,'crm.approve_stage_change') AND sgi_avisos_privado.permiso(p_actor,'crm.view') WHEN n.url_destino='/crm' THEN sgi_avisos_privado.permiso(p_actor,'crm.view') ELSE sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'crm.scope_all') END
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 500
 ) q;
 RETURN jsonb_build_object('items',legado||eventos);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- El portal mantiene sus controles de titularidad; los nuevos avisos solo pertenecen a la persona autenticada.
ALTER FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RENAME TO sp_portal_cliente_alertas_legado_v1;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE base jsonb; persona bigint; items jsonb;
BEGIN
 base:=public.sp_portal_cliente_alertas_legado_v1(p_actor);
 persona:=sgi_avisos_privado.persona_activa(p_actor);
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items FROM (
  SELECT jsonb_build_object('id','EVENTO:'||n.id_notificacion,'tipo','EVENTO_FINANCIERO','nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'cuota-rechazada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-venta:%' THEN 'venta-observada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-sep:%' THEN 'sep-observada:'||split_part(n.referencia_id,':',2)
    ELSE 'evento:'||n.id_notificacion END,'titulo',n.titulo,'mensaje',n.mensaje,'fecha',n.fecha_generacion,'ruta',n.url_destino) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_BACKOFFICE' AND n.activo AND n.fecha_expiracion>now()
   AND CASE WHEN n.url_destino='/finanzas' THEN sgi_avisos_privado.permiso(p_actor,'finance.view') WHEN n.url_destino='/crm?tab=retrocesos' THEN sgi_avisos_privado.permiso(p_actor,'crm.approve_stage_change') AND sgi_avisos_privado.permiso(p_actor,'crm.view') WHEN n.url_destino='/crm' THEN sgi_avisos_privado.permiso(p_actor,'crm.view') ELSE sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'crm.scope_all') END
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 500
 ) q;
 RETURN jsonb_build_object('items',legado||eventos);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- El portal mantiene sus controles de titularidad; los nuevos avisos solo pertenecen a la persona autenticada.
ALTER FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RENAME TO sp_portal_cliente_alertas_legado_v1;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE base jsonb; persona bigint; items jsonb;
BEGIN
 base:=public.sp_portal_cliente_alertas_legado_v1(p_actor);
 persona:=sgi_avisos_privado.persona_activa(p_actor);
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items FROM (
  SELECT jsonb_build_object('id','EVENTO:'||n.id_notificacion,'tipo','EVENTO_FINANCIERO','nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'VOUCHER_RECHAZADO' WHEN n.referencia_id LIKE 'observacion-voucher:%' THEN 'VOUCHER_PENDIENTE' ELSE 'EVENTO_FINANCIERO' END,'nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'pago-cliente:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id ~ '^voucher:[0-9]+:RECHAZADO,'mensaje',n.mensaje,'fecha',n.fecha_generacion,'ruta',n.url_destino) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_BACKOFFICE' AND n.activo AND n.fecha_expiracion>now()
   AND CASE WHEN n.url_destino='/finanzas' THEN sgi_avisos_privado.permiso(p_actor,'finance.view') WHEN n.url_destino='/crm?tab=retrocesos' THEN sgi_avisos_privado.permiso(p_actor,'crm.approve_stage_change') AND sgi_avisos_privado.permiso(p_actor,'crm.view') WHEN n.url_destino='/crm' THEN sgi_avisos_privado.permiso(p_actor,'crm.view') ELSE sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'crm.scope_all') END
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 500
 ) q;
 RETURN jsonb_build_object('items',legado||eventos);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- El portal mantiene sus controles de titularidad; los nuevos avisos solo pertenecen a la persona autenticada.
ALTER FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RENAME TO sp_portal_cliente_alertas_legado_v1;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE base jsonb; persona bigint; items jsonb;
BEGIN
 base:=public.sp_portal_cliente_alertas_legado_v1(p_actor);
 persona:=sgi_avisos_privado.persona_activa(p_actor);
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items FROM (
  SELECT jsonb_build_object('id','EVENTO:'||n.id_notificacion,'tipo','EVENTO_FINANCIERO','nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
 THEN 'cuota-rechazada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-venta:%' THEN 'venta-observada:'||split_part(n.referencia_id,':',2)
    WHEN n.referencia_id LIKE 'observacion-sep:%' THEN 'sep-observada:'||split_part(n.referencia_id,':',2)
    ELSE 'evento:'||n.id_notificacion END,'titulo',n.titulo,'mensaje',n.mensaje,'fecha',n.fecha_generacion,'ruta',n.url_destino) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_BACKOFFICE' AND n.activo AND n.fecha_expiracion>now()
   AND CASE WHEN n.url_destino='/finanzas' THEN sgi_avisos_privado.permiso(p_actor,'finance.view') WHEN n.url_destino='/crm?tab=retrocesos' THEN sgi_avisos_privado.permiso(p_actor,'crm.approve_stage_change') AND sgi_avisos_privado.permiso(p_actor,'crm.view') WHEN n.url_destino='/crm' THEN sgi_avisos_privado.permiso(p_actor,'crm.view') ELSE sgi_avisos_privado.permiso(p_actor,'sales.view') OR sgi_avisos_privado.permiso(p_actor,'crm.scope_all') END
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 500
 ) q;
 RETURN jsonb_build_object('items',legado||eventos);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_avisos_comerciales_v1(bigint) TO sigi_app_user,sgi_backend_user;

-- El portal mantiene sus controles de titularidad; los nuevos avisos solo pertenecen a la persona autenticada.
ALTER FUNCTION public.sp_portal_cliente_alertas_v1(bigint) RENAME TO sp_portal_cliente_alertas_legado_v1;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_legado_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
DECLARE base jsonb; persona bigint; items jsonb;
BEGIN
 base:=public.sp_portal_cliente_alertas_legado_v1(p_actor);
 persona:=sgi_avisos_privado.persona_activa(p_actor);
 SELECT coalesce(jsonb_agg(x ORDER BY x->>'fechaEvento' DESC,x->>'id'),'[]') INTO items FROM (
  SELECT jsonb_build_object('id','EVENTO:'||n.id_notificacion,'tipo','EVENTO_FINANCIERO','nivel','info','titulo',n.titulo,'detalle',n.mensaje,'ruta','/portal/pagos','accion','Consultar pagos','fechaEvento',n.fecha_generacion) x
  FROM public.not_notificaciones n WHERE n.id_persona=persona AND n.referencia_modulo='AVISOS_PORTAL' AND n.activo AND n.fecha_expiracion>now()
  ORDER BY n.fecha_generacion DESC,n.id_notificacion DESC LIMIT 200
 ) q;
 items:=coalesce(base->'items','[]')||items;
 RETURN base||jsonb_build_object('items',items,'total',jsonb_array_length(items));
END $$;
REVOKE ALL ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_portal_cliente_alertas_v1(bigint) TO sigi_app_user,sgi_backend_user,service_role;

-- Persistir lecturas por usuario, incluyendo alertas dinámicas que no tienen fila de not_notificaciones.
CREATE TABLE sgi_avisos_privado.lecturas(
 id_usuario bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave text NOT NULL CHECK(clave ~ '^[A-Za-z0-9_:-]{1,150}$'), leida_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_usuario,clave)
);
ALTER TABLE sgi_avisos_privado.lecturas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_avisos_privado.lecturas FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_backoffice_avisos_lecturas_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 RETURN jsonb_build_object('ids',coalesce((SELECT jsonb_agg(clave ORDER BY leida_en,clave) FROM (SELECT clave,leida_en FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave LIMIT 10000) q),'[]'));
END $$;
CREATE FUNCTION public.sp_backoffice_avisos_marcar_v1(p_actor bigint,p_ids jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,pg_temp AS $$
BEGIN
 IF sgi_avisos_privado.persona_activa(p_actor) IS NULL THEN RAISE EXCEPTION 'DENEGADO|Usuario inactivo.'; END IF;
 IF jsonb_typeof(p_ids) IS DISTINCT FROM 'array' OR jsonb_array_length(p_ids)>500 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(p_ids) s WHERE s IS NULL OR s !~ '^[A-Za-z0-9_:-]{1,150}$') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Claves de avisos inválidas.'; END IF;
 PERFORM 1 FROM public.seg_usuarios WHERE id_usuario=p_actor FOR UPDATE;
 INSERT INTO sgi_avisos_privado.lecturas(id_usuario,clave) SELECT DISTINCT p_actor,s FROM jsonb_array_elements_text(p_ids) s ON CONFLICT DO NOTHING;
 DELETE FROM sgi_avisos_privado.lecturas l WHERE l.id_usuario=p_actor AND l.clave IN (SELECT clave FROM sgi_avisos_privado.lecturas WHERE id_usuario=p_actor ORDER BY leida_en DESC,clave OFFSET 10000);
 RETURN jsonb_build_object('ok',true);
END $$;
REVOKE ALL ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_backoffice_avisos_lecturas_v1(bigint),public.sp_backoffice_avisos_marcar_v1(bigint,jsonb) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_avisos_privado FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
