BEGIN;
CREATE TABLE sgi_finanzas_privado.voucher_observaciones_portal_v1(
 id_observacion uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 id_voucher bigint NOT NULL REFERENCES public.pag_vouchers(id_voucher),
 id_pago bigint NOT NULL REFERENCES public.pag_pagos(id_pago),
 id_cliente bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 id_revisor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 10 AND 250),
 observado_en timestamptz NOT NULL DEFAULT now(),
 cerrado_en timestamptz,
 subsanado_en timestamptz,
 datos_anteriores jsonb,
 datos_nuevos jsonb
);
CREATE UNIQUE INDEX uq_voucher_observacion_portal_activa ON sgi_finanzas_privado.voucher_observaciones_portal_v1(id_voucher) WHERE cerrado_en IS NULL;
ALTER TABLE sgi_finanzas_privado.voucher_observaciones_portal_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_finanzas_privado.voucher_observaciones_portal_v1 FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION sgi_finanzas_privado.fn_cliente_origen_voucher_v1(p_voucher bigint) RETURNS bigint
LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT c.id_actor FROM (
  SELECT id_actor,id_pago,id_voucher,id_venta FROM public.pag_cargas_voucher_cuota
  UNION ALL SELECT id_actor,id_pago,id_voucher,id_venta FROM public.pag_cargas_voucher_inicial_v1
 ) c JOIN public.pag_pagos p ON p.id_pago=c.id_pago AND p.id_venta=c.id_venta AND p.id_usuario_registro=c.id_actor
 JOIN public.pag_vouchers v ON v.id_voucher=c.id_voucher AND v.id_pago=p.id_pago
 WHERE v.id_voucher=p_voucher AND v.activo AND p.id_reserva IS NULL
 AND EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=c.id_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo='CLIENTE')
 LIMIT 1
$$;
CREATE FUNCTION sgi_finanzas_privado.fn_bloquear_voucher_portal_v1(p_voucher bigint) RETURNS public.pag_pagos
LANGUAGE plpgsql SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE p public.pag_pagos%ROWTYPE;
BEGIN
 SELECT pp.* INTO p FROM public.pag_vouchers v JOIN public.pag_pagos pp USING(id_pago) WHERE v.id_voucher=p_voucher;
 IF p.id_pago IS NULL OR sgi_finanzas_privado.fn_cliente_origen_voucher_v1(p_voucher) IS NULL THEN RAISE EXCEPTION 'PORTAL_CARGA_NO_AUTORIZADA|Comprobante no subsanable.'; END IF;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=p.id_plan_pago FOR UPDATE;
 SELECT * INTO STRICT p FROM public.pag_pagos WHERE id_pago=p.id_pago FOR UPDATE;
 PERFORM 1 FROM public.pag_vouchers WHERE id_voucher=p_voucher FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago WHERE v.id_voucher=p_voucher AND v.activo AND ev.codigo='PENDIENTE' AND ep.codigo='REGISTRADO')
 OR p.fecha_confirmacion IS NOT NULL OR EXISTS(SELECT 1 FROM public.fin_movimientos m WHERE m.id_pago=p.id_pago) OR EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo) THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|El pago ya no admite corrección.'; END IF;
 RETURN p;
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_observar_voucher_portal_v1(p_actor bigint,p_voucher bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE p public.pag_pagos%ROWTYPE; obs uuid;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere revisión financiera.'; END IF;
 IF p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 10 AND 250 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Motivo de 10 a 250 caracteres requerido.'; END IF;
 p:=sgi_finanzas_privado.fn_bloquear_voucher_portal_v1(p_voucher);
 INSERT INTO sgi_finanzas_privado.voucher_observaciones_portal_v1(id_voucher,id_pago,id_cliente,id_revisor,motivo) VALUES(p_voucher,p.id_pago,p.id_usuario_registro,p_actor,btrim(p_motivo)) RETURNING id_observacion INTO obs;
 RETURN jsonb_build_object('success',true,'idObservacion',obs,'idPago',p.id_pago,'estado','OBSERVADO');
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_subsanar_datos_voucher_v1(p_actor bigint,p_voucher bigint,p_cuenta bigint,p_fecha date,p_referencia varchar) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE p public.pag_pagos%ROWTYPE; o sgi_finanzas_privado.voucher_observaciones_portal_v1%ROWTYPE; ref text; metodo text; requiere boolean;
BEGIN
 IF sgi_finanzas_privado.fn_cliente_origen_voucher_v1(p_voucher) IS DISTINCT FROM p_actor OR p_actor IS NULL THEN RAISE EXCEPTION 'PORTAL_CARGA_NO_AUTORIZADA|Comprobante no autorizado.'; END IF;
 p:=sgi_finanzas_privado.fn_bloquear_voucher_portal_v1(p_voucher);
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p.id_venta);
 SELECT * INTO o FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 WHERE id_voucher=p_voucher AND id_cliente=p_actor AND cerrado_en IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|No existe observación pendiente.'; END IF;
 SELECT codigo,requiere_numero_operacion INTO STRICT metodo,requiere FROM public.cfg_metodos_pago WHERE id_metodo_pago=p.id_metodo_pago;
 ref:=nullif(btrim(p_referencia),'');
 IF p_fecha IS NULL OR p_fecha NOT BETWEEN DATE '2000-01-01' AND (now() AT TIME ZONE 'America/Lima')::date OR length(coalesce(ref,''))>100 OR (requiere AND ref IS NULL) OR (metodo='EFECTIVO' AND ref IS NOT NULL) THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Revise fecha y referencia.'; END IF;
 PERFORM sgi_finanzas_privado.fn_portal_cuenta_receptora_validar_v1(p_cuenta,p.id_moneda,p.id_metodo_pago);
 IF ref IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_pagos q JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE q.id_pago<>p.id_pago AND q.id_metodo_pago=p.id_metodo_pago AND q.id_cuenta_declarada=p_cuenta AND btrim(q.numero_operacion)=ref AND e.codigo IN('REGISTRADO','CONFIRMADO')) THEN RAISE EXCEPTION 'PORTAL_PAGO_DUPLICADO|Referencia ya registrada.'; END IF;
 UPDATE public.pag_pagos SET id_cuenta_declarada=p_cuenta,fecha_operacion=p_fecha::timestamp AT TIME ZONE 'America/Lima',numero_operacion=ref,fecha_actualizacion=now() WHERE id_pago=p.id_pago;
 UPDATE public.pag_cargas_voucher_cuota SET id_cuenta_declarada=p_cuenta,fecha_operacion=p_fecha,numero_operacion=ref WHERE id_pago=p.id_pago AND id_voucher=p_voucher;
 UPDATE public.pag_cargas_voucher_inicial_v1 SET id_cuenta_declarada=p_cuenta,fecha_operacion=p_fecha,numero_operacion=ref WHERE id_pago=p.id_pago AND id_voucher=p_voucher;
 UPDATE sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g SET id_cuenta=p_cuenta FROM public.pag_cargas_voucher_cuota c WHERE c.id_carga=g.id_carga AND c.id_voucher=p_voucher;
 UPDATE sgi_finanzas_privado.voucher_observaciones_portal_v1 SET cerrado_en=now(),subsanado_en=now(),datos_anteriores=jsonb_build_object('cuenta',p.id_cuenta_declarada,'fecha',p.fecha_operacion,'referencia',p.numero_operacion),datos_nuevos=jsonb_build_object('cuenta',p_cuenta,'fecha',p_fecha,'referencia',ref) WHERE id_observacion=o.id_observacion;
 RETURN jsonb_build_object('success',true,'idPago',p.id_pago,'idVoucher',p_voucher,'estado','SUBSANADO');
END $$;
CREATE FUNCTION sgi_finanzas_privado.fn_proteger_voucher_observado_v1() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE estado text;
BEGIN
 IF TG_TABLE_NAME='pag_vouchers' THEN
  SELECT codigo INTO estado FROM public.cfg_estados_voucher WHERE id_estado_voucher=NEW.id_estado_voucher;
  IF estado='APROBADO' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 WHERE id_voucher=NEW.id_voucher AND cerrado_en IS NULL) THEN RAISE EXCEPTION 'SUBSANACION_PENDIENTE|El cliente debe corregir los datos antes de aprobar.'; END IF;
  IF estado='RECHAZADO' THEN UPDATE sgi_finanzas_privado.voucher_observaciones_portal_v1 SET cerrado_en=now() WHERE id_voucher=NEW.id_voucher AND cerrado_en IS NULL; END IF;
 ELSE
  SELECT codigo INTO estado FROM public.cfg_estados_pago WHERE id_estado_pago=NEW.id_estado_pago;
  IF estado='CONFIRMADO' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 WHERE id_pago=NEW.id_pago AND cerrado_en IS NULL) THEN RAISE EXCEPTION 'SUBSANACION_PENDIENTE|El cliente debe corregir los datos antes de confirmar.'; END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_voucher_observado_portal BEFORE UPDATE OF id_estado_voucher ON public.pag_vouchers FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.fn_proteger_voucher_observado_v1();
CREATE TRIGGER trg_pago_observado_portal BEFORE UPDATE OF id_estado_pago ON public.pag_pagos FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.fn_proteger_voucher_observado_v1();
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_cliente_origen_voucher_v1(bigint),sgi_finanzas_privado.fn_bloquear_voucher_portal_v1(bigint),sgi_finanzas_privado.fn_proteger_voucher_observado_v1(),sgi_finanzas_privado.sp_fin_observar_voucher_portal_v1(bigint,bigint,text),sgi_finanzas_privado.sp_portal_subsanar_datos_voucher_v1(bigint,bigint,bigint,date,varchar) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_observar_voucher_portal_v1(bigint,bigint,text),sgi_finanzas_privado.sp_portal_subsanar_datos_voucher_v1(bigint,bigint,bigint,date,varchar) TO sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v2(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_destino character varying DEFAULT 'TODOS'::character varying, p_proyecto bigint DEFAULT NULL::bigint, p_metodo character varying DEFAULT 'TODOS'::character varying, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date, p_cuenta bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');
 v_busqueda text:=coalesce(nullif(btrim(p_busqueda),''),'');
 v_total integer;
 v_items jsonb;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso a comprobantes financieros.'; END IF;
 IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR (p_cuenta IS NOT NULL AND p_cuenta<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
  IF p_destino IS NULL OR p_destino NOT IN('TODOS','CUOTA','INICIAL','HISTORICO') OR v_estado NOT IN('TODOS','PENDIENTE','APROBADO','RECHAZADO')
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
    OR length(v_busqueda)>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes incorrectos.'; END IF;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      CASE WHEN ev.codigo='PENDIENTE' AND pe.codigo='REGISTRADO' THEN sgi_finanzas_privado.fn_fin_cuota_previa_revision_v1(v.id_voucher) END AS cuota_previa_revision,
      (SELECT min(q.fecha_vencimiento) FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(p.id_plan_pago) d JOIN public.pag_cuotas q USING(id_cuota) WHERE d.id_voucher=v.id_voucher) AS vencimiento_prioridad,
      (sgi_finanzas_privado.fn_cliente_origen_voucher_v1(v.id_voucher) IS NOT NULL) AS subsanable_portal, EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS observacion_pendiente, (SELECT o.motivo FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS motivo_observacion,p.id_pago,p.fecha_operacion,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,
      mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      coalesce(p.id_cuenta_declarada,(SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher)) AS id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      COALESCE(titular.nombre_cliente,'') AS nombre_cliente,
      COALESCE(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto) AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde) AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT count(*)::integer INTO v_total FROM disponibles;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      CASE WHEN ev.codigo='PENDIENTE' AND pe.codigo='REGISTRADO' THEN sgi_finanzas_privado.fn_fin_cuota_previa_revision_v1(v.id_voucher) END AS cuota_previa_revision,
      (SELECT min(q.fecha_vencimiento) FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(p.id_plan_pago) d JOIN public.pag_cuotas q USING(id_cuota) WHERE d.id_voucher=v.id_voucher) AS vencimiento_prioridad,
      (sgi_finanzas_privado.fn_cliente_origen_voucher_v1(v.id_voucher) IS NOT NULL) AS subsanable_portal, EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS observacion_pendiente, (SELECT o.motivo FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.cerrado_en IS NULL) AS motivo_observacion,p.id_pago,p.fecha_operacion,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      coalesce(p.id_cuenta_declarada,(SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher)) AS id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      coalesce(titular.nombre_cliente,'') AS nombre_cliente,
      coalesce(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto) AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde) AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY CASE WHEN estado_voucher='PENDIENTE' AND estado_pago='REGISTRADO' THEN 0 ELSE 1 END, CASE WHEN estado_voucher='PENDIENTE' THEN vencimiento_prioridad END ASC NULLS LAST, CASE WHEN estado_voucher='PENDIENTE' THEN fecha_carga END ASC NULLS LAST,id_voucher DESC),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT * FROM disponibles ORDER BY CASE WHEN estado_voucher='PENDIENTE' AND estado_pago='REGISTRADO' THEN 0 ELSE 1 END, CASE WHEN estado_voucher='PENDIENTE' THEN vencimiento_prioridad END ASC NULLS LAST, CASE WHEN estado_voucher='PENDIENTE' THEN fecha_carga END ASC NULLS LAST,id_voucher DESC
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) t;

 RETURN jsonb_build_object(
   'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',p_pagina,'tamano',p_tamano,
   'paginas',greatest(1,ceil(v_total::numeric/p_tamano)::integer));
END;
$function$
;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_vouchers_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_operaciones jsonb;
  v_metodos jsonb;
  v_comprobantes jsonb;
  v_amortizaciones jsonb;
BEGIN
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVenta',(op.value->>'id_venta')::bigint,
    'codigoVenta',op.value->>'codigo_venta',
    'proyecto',op.value->>'proyecto',
    'manzana',op.value->>'manzana',
    'numeroLote',op.value->>'numero_lote',
    'planActivo',(op.value->'financiamiento'->>'idPlanPago') IS NOT NULL,
    'idPlan',(op.value->'financiamiento'->>'idPlanPago')::bigint,
    'saldoInicial',coalesce((op.value->'financiamiento'->>'saldoInicial')::numeric,0),
    'cuotas',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idCuota',c.id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),
        'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
        'saldo',public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota),
        'enRevision',sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(c.id_plan_pago,c.id_cuota,NULL::uuid) IS NULL
      ) ORDER BY c.numero_cuota)
      FROM public.pag_cuotas c
      JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
      WHERE c.id_plan_pago=(op.value->'financiamiento'->>'idPlanPago')::bigint
        AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA')
        AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
    ),'[]'::jsonb)
  ) ORDER BY (op.value->>'id_venta')::bigint),'[]'::jsonb)
  INTO v_operaciones
  FROM jsonb_array_elements(v_resumen->'operaciones') op(value);

  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idMetodoPago',m.id_metodo_pago,'nombre',m.nombre,'codigo',m.codigo)
    ORDER BY m.id_metodo_pago),'[]'::jsonb)
  INTO v_metodos
  FROM public.cfg_metodos_pago m WHERE m.activo;

  WITH autorizadas AS (
    SELECT DISTINCT (o.value->>'id_venta')::bigint AS id_venta
    FROM jsonb_array_elements(v_resumen->'operaciones') o(value)
  ), cargas AS (
    SELECT c.id_venta,c.id_cuota,c.id_pago,c.id_voucher,
      'CUOTA'::text AS destino
    FROM public.pag_cargas_voucher_cuota c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT c.id_venta,NULL::bigint,c.id_pago,c.id_voucher,
      'INICIAL'::text
    FROM public.pag_cargas_voucher_inicial_v1 c
    WHERE c.id_voucher IS NOT NULL
    UNION ALL
    SELECT a.id_venta,NULL::bigint,x.id_pago,x.id_voucher,'PREPAGO'::text
    FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
    WHERE a.estado IN ('APLICADA','REVERTIDA')
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idVoucher',v.id_voucher,'codigoVoucher',sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUO' WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INI' WHEN c.destino='PREPAGO' THEN 'PRE' WHEN p.id_reserva IS NOT NULL THEN 'SEP' ELSE 'OTR' END,v.id_voucher,v.fecha_creacion),
    'idVenta',p.id_venta,'codigoVenta',venta.codigo,
    'destino',c.destino,'numeroCuota',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(q.id_cuota),'idCuota',q.id_cuota,'idPlan',p.id_plan_pago,
    'estadoPrepago',CASE WHEN c.destino='PREPAGO' THEN (SELECT a.estado FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x USING(id_solicitud) WHERE x.id_pago=p.id_pago) END,
    'monto',p.monto,'metodoPago',mp.nombre,'cuentaDeclarada',(SELECT c.nombre FROM public.fin_cuentas_financieras c WHERE c.id_cuenta_financiera=p.id_cuenta_declarada),
    'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRegistro',to_char(v.fecha_carga AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRevision',CASE WHEN v.fecha_validacion IS NULL THEN NULL
      ELSE to_char(v.fecha_validacion AT TIME ZONE 'America/Lima','YYYY-MM-DD') END,
    'estadoVoucher',ev.codigo,'estadoPago',ep.codigo,'idCuentaDeclarada',p.id_cuenta_declarada,'idMetodoPago',p.id_metodo_pago,'codigoMetodo',mp.codigo,'observacionPendiente',EXISTS(SELECT 1 FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.id_cliente=p_actor AND o.cerrado_en IS NULL),'motivoObservacion',(SELECT o.motivo FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.id_cliente=p_actor AND o.cerrado_en IS NULL),'idObservacion',(SELECT o.id_observacion FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o WHERE o.id_voucher=v.id_voucher AND o.id_cliente=p_actor AND o.cerrado_en IS NULL),
    'montoAplicado',coalesce((
      SELECT sum(a.monto_aplicado)
      FROM public.pag_aplicaciones_pago a
      WHERE a.id_pago=p.id_pago AND a.id_plan_pago=p.id_plan_pago
        AND a.activo AND ep.codigo='CONFIRMADO'
    ),0),
    'numeroOperacion',p.numero_operacion,
    'nombreArchivo',v.nombre_archivo_original,
    'motivoRechazo',CASE WHEN ev.codigo='RECHAZADO' THEN v.motivo_rechazo ELSE NULL END
  ) ORDER BY v.fecha_carga DESC,v.id_voucher DESC),'[]'::jsonb)
  INTO v_comprobantes
  FROM cargas c
  JOIN autorizadas propia ON propia.id_venta=c.id_venta
  JOIN public.pag_vouchers v ON v.id_voucher=c.id_voucher
    AND v.id_pago=c.id_pago AND v.activo
  JOIN public.pag_pagos p ON p.id_pago=c.id_pago
    AND p.id_venta=c.id_venta AND p.id_reserva IS NULL
  JOIN public.ven_ventas venta ON venta.id_venta=p.id_venta
  JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
  JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
  LEFT JOIN public.pag_cuotas q ON q.id_cuota=c.id_cuota
    AND q.id_plan_pago=p.id_plan_pago;

  -- Historial de evidencias de prepago: nunca fabrica un pago ni un voucher contable.
  SELECT coalesce(jsonb_agg(jsonb_build_object(
   'idSolicitud',a.id_solicitud,'idCarga',e.id_carga,'idVenta',a.id_venta,'codigoVenta',venta.codigo,
   'codigoSolicitud',sgi_finanzas_privado.fn_codigo_solicitud_prepago_v1(a.numero_publico,a.creado_en),
   'codigoPago',p.codigo,'idVoucher',x.id_voucher,'modalidad',a.modalidad,
   'estado',CASE WHEN x.id_solicitud IS NOT NULL AND rect.id_solicitud IS NOT NULL THEN 'RECTIFICADA' WHEN x.id_solicitud IS NOT NULL THEN 'APLICADA' ELSE e.estado END,
   'monto',e.monto_declarado,'fechaRegistro',to_char(e.recibido_en AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
   'fechaOperacion',e.fecha_declarada,'metodo',mp.nombre,'cuenta',coalesce(cd.nombre,cv.nombre),
   'numeroOperacion',e.numero_declarado,'nombreArchivo',e.nombre_archivo,'mensaje',e.mensaje,
   'capitalAntes',a.capital_antes,'capitalDespues',a.simulacion->'capitalDespues',
   'cuotaReferencia',a.simulacion->'cuotaReferencia','cantidadCuotas',a.simulacion->'cantidadCuotas',
   'ahorro',coalesce(a.simulacion->'ahorroTotalIntereses',a.simulacion->'ahorroEstimado')
  ) ORDER BY e.recibido_en DESC,e.id_carga),'[]'::jsonb)
  INTO v_amortizaciones
  FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a
  JOIN public.ven_ventas venta USING(id_venta)
  JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud)
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=e.id_metodo_pago
  LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_carga=e.id_carga
  LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 rect ON rect.id_solicitud=a.id_solicitud
  LEFT JOIN public.pag_pagos p ON p.id_pago=x.id_pago
  LEFT JOIN public.fin_cuentas_financieras cd ON cd.id_cuenta_financiera=e.id_cuenta_declarada
  LEFT JOIN public.fin_cuentas_financieras cv ON cv.id_cuenta_financiera=e.id_cuenta_verificada
  WHERE a.id_actor=p_actor AND e.id_actor=p_actor AND e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')
    AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'idVenta')::bigint=a.id_venta);
  RETURN jsonb_build_object(
    'operaciones',v_operaciones,'metodos',v_metodos,
    'cuentas',CASE WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'planActivo')::boolean) THEN sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1() ELSE '[]'::jsonb END,
    'amortizaciones',v_amortizaciones,'comprobantes',v_comprobantes,'total',jsonb_array_length(v_comprobantes),
    'moneda','PEN',
    'advertencia','Registrar un voucher no acredita ni descuenta una cuota. Finanzas revisa el archivo y solo las aplicaciones confirmadas reducen el saldo.'
  );
END;
$function$
;
COMMIT;
