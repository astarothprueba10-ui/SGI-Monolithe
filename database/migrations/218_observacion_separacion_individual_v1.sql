-- 218: observación individual sin liberar lote y nueva versión documental.
BEGIN;
CREATE TABLE IF NOT EXISTS sgi_finanzas_privado.separacion_observaciones_v1 (
 id_voucher bigint PRIMARY KEY REFERENCES public.pag_vouchers(id_voucher),
 id_reserva bigint NOT NULL REFERENCES public.ven_reservas(id_reserva),
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 motivo text NOT NULL CHECK (length(btrim(motivo)) BETWEEN 10 AND 250),
 fecha timestamptz NOT NULL DEFAULT now(),
 id_voucher_nuevo bigint UNIQUE REFERENCES public.pag_vouchers(id_voucher),
 subsanado_en timestamptz,
 CHECK ((id_voucher_nuevo IS NULL)=(subsanado_en IS NULL))
);
ALTER TABLE sgi_finanzas_privado.separacion_observaciones_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.separacion_observaciones_v1 FROM PUBLIC,anon,authenticated,sgi_backend_user,sigi_app_user;
CREATE OR REPLACE FUNCTION public.sp_fin_observar_separacion_individual_v1(p_actor bigint,p_voucher bigint,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
DECLARE x record; evento bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere revisión financiera.'; END IF;
 IF p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 10 AND 250 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Motivo de 10 a 250 caracteres requerido.'; END IF;
 SELECT p.id_pago,p.id_reserva,r.id_lote INTO x FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago) JOIN public.ven_reservas r USING(id_reserva) WHERE v.id_voucher=p_voucher AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago);
 IF NOT FOUND THEN RAISE EXCEPTION 'OPERACION_INVALIDA|Solo separación individual.'; END IF;
 PERFORM 1 FROM public.inm_lotes WHERE id_lote=x.id_lote FOR UPDATE;
 PERFORM 1 FROM public.ven_reservas WHERE id_reserva=x.id_reserva FOR UPDATE;
 PERFORM 1 FROM public.pag_pagos WHERE id_pago=x.id_pago FOR UPDATE;
 PERFORM 1 FROM public.pag_vouchers WHERE id_voucher=p_voucher FOR UPDATE;
 IF NOT EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) JOIN public.cfg_estados_pago ep USING(id_estado_pago)
 JOIN public.ven_reservas rr USING(id_reserva) JOIN public.cfg_estados_reserva er USING(id_estado_reserva) JOIN public.inm_lotes l USING(id_lote) JOIN public.cfg_estados_lote el USING(id_estado_lote)
 WHERE v.id_voucher=p_voucher AND v.activo AND ev.codigo='PENDIENTE' AND ep.codigo='REGISTRADO' AND er.codigo='PENDIENTE' AND el.codigo='RESERVADO' AND rr.fecha_vencimiento>now()
 AND p.fecha_confirmacion IS NULL AND NOT EXISTS(SELECT 1 FROM public.fin_movimientos m WHERE m.id_pago=p.id_pago))
 OR EXISTS(SELECT 1 FROM public.ven_ventas ve JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE ve.id_lote=x.id_lote AND e.codigo<>'ANULADA')
 THEN RAISE EXCEPTION 'OPERACION_INVALIDA|La reserva ya no admite observación.'; END IF;
 INSERT INTO sgi_finanzas_privado.separacion_observaciones_v1(id_voucher,id_reserva,id_actor,motivo) VALUES(p_voucher,x.id_reserva,p_actor,btrim(p_motivo));
 SELECT public.sp_registrar_auditoria(p_actor,'CRM'::varchar,'OBSERVACION_SEPARACION'::varchar,'SEPARACION'::varchar,x.id_reserva::text::varchar,'EXITOSO'::varchar,'Observación documental sin liberar lote'::varchar,jsonb_build_object('idVoucher',p_voucher,'motivo',btrim(p_motivo))) INTO evento;
 IF evento IS NULL THEN RAISE EXCEPTION 'AUDITORIA_FALLIDA|No se registró auditoría.'; END IF;
 RETURN jsonb_build_object('success',true,'estado','OBSERVADA','idReserva',x.id_reserva,'idVoucher',p_voucher);
END;
$fn$;
REVOKE ALL ON FUNCTION public.sp_fin_observar_separacion_individual_v1(bigint,bigint,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_fin_observar_separacion_individual_v1(bigint,bigint,text) TO sgi_backend_user,sigi_app_user;


CREATE OR REPLACE FUNCTION public.sp_crm_contexto_subsanacion_sep_v1(p_actor bigint, p_reserva bigint, p_voucher bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r record; individual record;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
 OR NOT public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,p_reserva)
 THEN RAISE EXCEPTION 'DENEGADO|No autorizado para subsanar.'; END IF;
 SELECT p.id_pago,p.monto,l.id_lote,pr.id_prospecto INTO individual
 FROM sgi_finanzas_privado.separacion_observaciones_v1 o
 JOIN public.pag_vouchers v USING(id_voucher) JOIN public.pag_pagos p USING(id_pago)
 JOIN public.ven_reservas rr ON rr.id_reserva=p.id_reserva JOIN public.inm_lotes l ON l.id_lote=rr.id_lote
 JOIN public.cfg_estados_reserva er ON er.id_estado_reserva=rr.id_estado_reserva JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
 JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 JOIN LATERAL (SELECT pr.id_prospecto FROM public.crm_prospectos pr JOIN public.crm_prospectos_intereses i USING(id_prospecto)
 WHERE pr.id_persona=rr.id_persona AND i.id_proyecto=l.id_proyecto AND i.activo AND public.fn_crm_puede_consultar_prospecto(p_actor,pr.id_prospecto)
 ORDER BY pr.id_prospecto DESC LIMIT 1) pr ON true
 WHERE o.id_voucher=p_voucher AND o.id_reserva=p_reserva AND p.id_reserva=p_reserva AND o.subsanado_en IS NULL
 AND v.activo AND ev.codigo='PENDIENTE' AND ep.codigo='REGISTRADO' AND er.codigo='PENDIENTE' AND el.codigo='RESERVADO'
 AND rr.fecha_vencimiento>now() AND p.fecha_confirmacion IS NULL
 AND NOT EXISTS(SELECT 1 FROM public.fin_movimientos m WHERE m.id_pago=p.id_pago)
 AND NOT EXISTS(SELECT 1 FROM public.ven_ventas ve JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE ve.id_lote=l.id_lote AND e.codigo<>'ANULADA');
 IF FOUND THEN RETURN jsonb_build_object('idGrupo',NULL,'idPago',individual.id_pago,'idProspecto',individual.id_prospecto,'idLote',individual.id_lote,'monto',individual.monto); END IF;
 SELECT g.id_grupo,g.id_prospecto,p.id_pago,p.monto,l.id_lote INTO r
 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago)
 JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago)
 JOIN public.ven_separaciones_grupo_v1 g USING(id_grupo)
 JOIN public.ven_reservas l ON l.id_reserva=p.id_reserva
 JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
 JOIN public.cfg_estados_pago ep USING(id_estado_pago)
 WHERE v.id_voucher=p_voucher AND v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO'
 AND g.estado='REQUIERE_REVISION'
 AND EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 gl WHERE gl.id_grupo=g.id_grupo AND gl.id_reserva=p_reserva)
 AND NOT EXISTS(SELECT 1 FROM public.fin_movimientos m WHERE m.id_pago=p.id_pago)
 AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_venta IS NOT NULL);
 IF NOT FOUND OR NOT coalesce(public.fn_crm_puede_consultar_prospecto(p_actor,r.id_prospecto),false)
 THEN RAISE EXCEPTION 'OPERACION_INVALIDA|El abono no admite subsanación.'; END IF;
 RETURN jsonb_build_object('idGrupo',r.id_grupo,'idPago',r.id_pago,'idProspecto',r.id_prospecto,'idLote',r.id_lote,'monto',r.monto);
END; $function$;

CREATE OR REPLACE FUNCTION public.sp_crm_subsanar_abono_sep_v1(p_actor bigint, p_reserva bigint, p_voucher bigint, p_archivo jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE ctx jsonb;g uuid;pid bigint;vid bigint;version integer; ruta text;mime text;ext text;huella text;nombre text;tam bigint;evento bigint;
BEGIN
 ctx:=public.sp_crm_contexto_subsanacion_sep_v1(p_actor,p_reserva,p_voucher);
 g:=(ctx->>'idGrupo')::uuid;pid:=(ctx->>'idPago')::bigint;
 IF g IS NULL THEN
  PERFORM 1 FROM public.inm_lotes WHERE id_lote=(ctx->>'idLote')::bigint FOR UPDATE;
  PERFORM 1 FROM public.ven_reservas WHERE id_reserva=p_reserva FOR UPDATE;
 ELSE
 PERFORM 1 FROM public.inm_lotes l JOIN public.ven_reservas r USING(id_lote) JOIN public.ven_separaciones_grupo_lotes_v1 gl USING(id_reserva) WHERE gl.id_grupo=g ORDER BY l.id_lote FOR UPDATE OF l;
 PERFORM 1 FROM public.ven_separaciones_grupo_v1 WHERE id_grupo=g FOR UPDATE;
 PERFORM 1 FROM public.ven_reservas r JOIN public.ven_separaciones_grupo_lotes_v1 gl USING(id_reserva) WHERE gl.id_grupo=g ORDER BY r.id_reserva FOR UPDATE OF r;
 END IF;
 PERFORM 1 FROM public.pag_pagos WHERE id_pago=pid FOR UPDATE;
 PERFORM 1 FROM public.pag_vouchers WHERE id_voucher=p_voucher FOR UPDATE;
 ctx:=public.sp_crm_contexto_subsanacion_sep_v1(p_actor,p_reserva,p_voucher);
 ruta:=p_archivo->>'claveArchivo';mime:=p_archivo->>'tipoMime';huella:=lower(p_archivo->>'hashSha256');nombre:=btrim(p_archivo->>'nombreArchivo');
 ext:=CASE mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' WHEN 'image/webp' THEN 'webp' END;
 IF ext IS NULL OR ruta IS NULL OR ruta!~('^separaciones/p-'||(ctx->>'idProspecto')||'/l-'||(ctx->>'idLote')||'/[0-9a-fA-F-]{36}[.]'||ext||'$')
 OR huella IS NULL OR huella!~'^[0-9a-f]{64}$' OR nombre IS NULL OR length(nombre) NOT BETWEEN 1 AND 255 OR nombre~'[[:cntrl:]]'
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Comprobante inválido.'; END IF;
 SELECT (metadata->>'size')::bigint INTO tam FROM storage.objects WHERE bucket_id='vouchers-separacion-private' AND name=ruta AND archived_at IS NULL AND NOT is_delete_marker AND lower(metadata->>'mimetype')=mime;
 IF tam IS NULL OR tam NOT BETWEEN 1 AND 5242880 OR tam IS DISTINCT FROM (p_archivo->>'tamanioBytes')::bigint THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Comprobante no disponible.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('separacion-acumulada-abonos-v1',154));
 IF EXISTS(SELECT 1 FROM public.pag_vouchers WHERE clave_archivo=ruta OR lower(hash_sha256)=huella) THEN RAISE EXCEPTION 'ARCHIVO_DUPLICADO|El comprobante ya fue registrado.'; END IF;
 SELECT coalesce(max(numero_version),0)+1 INTO version FROM public.pag_vouchers WHERE id_pago=pid;
 UPDATE public.pag_vouchers SET activo=false,fecha_actualizacion=now() WHERE id_voucher=p_voucher;
 vid:=nextval(pg_get_serial_sequence('public.pag_vouchers','id_voucher'));
 INSERT INTO public.pag_vouchers(id_voucher,id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,clave_archivo,tipo_mime,tamanio_bytes,hash_sha256,fecha_carga,id_usuario_carga,activo) OVERRIDING SYSTEM VALUE
 VALUES(vid,pid,(SELECT id_estado_voucher FROM public.cfg_estados_voucher WHERE codigo='PENDIENTE' AND activo),'VOU-SEP-'||vid,version,nombre,ruta,mime,tam,huella,now(),p_actor,true);
 UPDATE public.pag_pagos SET id_estado_pago=(SELECT id_estado_pago FROM public.cfg_estados_pago WHERE codigo='REGISTRADO' AND activo),
 fecha_anulacion=NULL,id_usuario_anulacion=NULL,motivo_anulacion=NULL,fecha_actualizacion=now() WHERE id_pago=pid;
 IF g IS NULL THEN
  UPDATE sgi_finanzas_privado.separacion_observaciones_v1 SET id_voucher_nuevo=vid,subsanado_en=now() WHERE id_voucher=p_voucher AND subsanado_en IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'OPERACION_INVALIDA|Observación ya resuelta.'; END IF;
 END IF;
 -- El grupo sigue retenido hasta una nueva aprobación; no se amplía su vigencia.
 SELECT public.sp_registrar_auditoria(p_actor,'CRM'::varchar,'SUBSANACION_ABONO_SEPARACION'::varchar,(CASE WHEN g IS NULL THEN 'SEPARACION' ELSE 'SEPARACION_GRUPO' END)::varchar,coalesce(g::text,p_reserva::text)::varchar,'EXITOSO'::varchar,'Nueva versión de comprobante rechazado'::varchar,jsonb_build_object('idPago',pid,'voucherAnterior',p_voucher,'voucherNuevo',vid,'version',version)) INTO evento;
 IF evento IS NULL THEN RAISE EXCEPTION 'AUDITORIA_FALLIDA|No se registró auditoría.'; END IF;
 RETURN jsonb_build_object('success',true,'idPago',pid,'idVoucher',vid,'version',version);
END; $function$;

CREATE OR REPLACE FUNCTION public.sp_finanzas_revisar_voucher_separacion_v1(p_actor bigint, p_id_voucher bigint, p_aprobar boolean, p_motivo text, p_observaciones text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_lote bigint;
    v_reserva bigint;
    v_pago bigint;
    v_estado_voucher varchar;
    v_estado_pago varchar;
    v_estado_reserva varchar;
    v_estado_lote varchar;
    v_vencimiento timestamptz;
    v_estado_voucher_nuevo integer;
    v_estado_pago_nuevo integer;
    v_estado_reserva_nuevo integer;
    v_estado_lote_nuevo integer;
    v_estado_lote_anterior integer;
    v_clave_archivo varchar;
BEGIN
    IF EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago) WHERE v.id_voucher=p_id_voucher) THEN
      RETURN public.sp_fin_revisar_abono_separacion_grupo_v1(p_actor,p_id_voucher,p_aprobar,p_motivo,p_observaciones);
    END IF;
    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor, 'finance.edit'::varchar),false) THEN
        RAISE EXCEPTION 'DENEGADO|Se requiere finance.edit para aprobar o rechazar.';
    END IF;
    IF p_id_voucher IS NULL OR p_id_voucher<=0 OR p_aprobar IS NULL THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Datos de decision invalidos.';
    END IF;
    IF p_observaciones IS NOT NULL AND length(p_observaciones)>500 THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Observaciones mayores a 500 caracteres.';
    END IF;
    IF NOT p_aprobar AND (p_motivo IS NULL OR length(btrim(p_motivo))<5
                         OR length(p_motivo)>255) THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Se requiere un motivo claro de rechazo.';
    END IF;

    SELECT r.id_lote,r.id_reserva,p.id_pago
      INTO v_lote,v_reserva,v_pago
      FROM public.pag_vouchers v
      JOIN public.pag_pagos p ON p.id_pago=v.id_pago AND p.id_reserva IS NOT NULL
      JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
     WHERE v.id_voucher=p_id_voucher;
    IF v_lote IS NULL THEN
        RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Voucher de separacion no existe.';
    END IF;

    -- Lock ordenado: lote -> reserva -> pago -> voucher.
    SELECT l.id_estado_lote, el.codigo INTO v_estado_lote_anterior, v_estado_lote
      FROM public.inm_lotes l
      JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
     WHERE l.id_lote=v_lote FOR UPDATE OF l;
    PERFORM 1 FROM public.ven_reservas WHERE id_reserva=v_reserva FOR UPDATE;
    PERFORM 1 FROM public.pag_pagos WHERE id_pago=v_pago FOR UPDATE;
    PERFORM 1 FROM public.pag_vouchers WHERE id_voucher=p_id_voucher FOR UPDATE;

    SELECT ev.codigo,ep.codigo,er.codigo,r.fecha_vencimiento,v.clave_archivo
      INTO v_estado_voucher,v_estado_pago,v_estado_reserva,v_vencimiento,v_clave_archivo
      FROM public.pag_vouchers v
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
      JOIN public.pag_pagos p ON p.id_pago=v.id_pago
      JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
      JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
      JOIN public.cfg_estados_reserva er ON er.id_estado_reserva=r.id_estado_reserva
     WHERE v.id_voucher=p_id_voucher AND p.id_pago=v_pago AND r.id_reserva=v_reserva AND v.activo;
    IF NOT FOUND THEN RAISE EXCEPTION 'OPERACION_INVALIDA|Comprobante sustituido o inactivo.'; END IF;
    IF p_aprobar AND v_estado_reserva<>'VENCIDA' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=p_id_voucher AND o.subsanado_en IS NULL) THEN RAISE EXCEPTION 'OPERACION_INVALIDA|El comprobante observado debe subsanarse antes de aprobar.'; END IF;
    -- Revisión documental independiente; jamás reactiva una reserva vencida.
    IF v_estado_reserva='VENCIDA' AND v_vencimiento<=now() THEN
      IF v_estado_voucher IS DISTINCT FROM 'PENDIENTE' OR v_estado_pago IS DISTINCT FROM 'REGISTRADO' THEN
        RAISE EXCEPTION 'OPERACION_INVALIDA|El comprobante ya fue evaluado.';
      END IF;
      IF p_aprobar AND NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-separacion-private' AND o.name=v_clave_archivo AND o.archived_at IS NULL AND o.is_delete_marker=false) THEN
        RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|El comprobante ya no existe en Storage.';
      END IF;
      UPDATE public.pag_vouchers SET id_estado_voucher=(SELECT id_estado_voucher FROM public.cfg_estados_voucher WHERE codigo=CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'RECHAZADO' END AND activo),
        fecha_validacion=now(),id_usuario_validacion=p_actor,observaciones_validacion=nullif(btrim(p_observaciones),''),motivo_rechazo=CASE WHEN NOT p_aprobar THEN btrim(p_motivo) END,fecha_actualizacion=now() WHERE id_voucher=p_id_voucher;
      UPDATE public.pag_pagos SET id_estado_pago=(SELECT id_estado_pago FROM public.cfg_estados_pago WHERE codigo=CASE WHEN p_aprobar THEN 'CONFIRMADO' ELSE 'ANULADO' END AND activo),
        fecha_confirmacion=CASE WHEN p_aprobar THEN now() END,id_usuario_confirmacion=CASE WHEN p_aprobar THEN p_actor END,
        fecha_anulacion=CASE WHEN NOT p_aprobar THEN now() END,id_usuario_anulacion=CASE WHEN NOT p_aprobar THEN p_actor END,motivo_anulacion=CASE WHEN NOT p_aprobar THEN btrim(p_motivo) END,fecha_actualizacion=now() WHERE id_pago=v_pago;
      RETURN jsonb_build_object('success',true,'id_voucher',p_id_voucher,'id_reserva',v_reserva,'estado_voucher',CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'RECHAZADO' END,'estado_pago',CASE WHEN p_aprobar THEN 'CONFIRMADO' ELSE 'ANULADO' END,'estado_reserva','VENCIDA','message','Comprobante revisado sin reactivar la separación vencida.');
    END IF;
    IF v_estado_voucher IS DISTINCT FROM 'PENDIENTE'
       OR v_estado_pago IS DISTINCT FROM 'REGISTRADO'
       OR v_estado_reserva IS DISTINCT FROM 'PENDIENTE' THEN
        RAISE EXCEPTION 'OPERACION_INVALIDA|El voucher ya fue evaluado o la reserva cambio de estado.';
    END IF;
    IF v_estado_lote IS DISTINCT FROM 'RESERVADO' THEN
        RAISE EXCEPTION 'LOTE_NO_DISPONIBLE|La reserva no controla un lote reservado.';
    END IF;
    IF EXISTS (
        SELECT 1 FROM public.ven_ventas ve
        JOIN public.cfg_estados_venta es ON es.id_estado_venta=ve.id_estado_venta
        WHERE ve.id_lote=v_lote AND es.codigo<>'ANULADA'
    ) THEN
        RAISE EXCEPTION 'VENTA_EXISTENTE|Existe un proceso de venta en curso; requiere revision manual.';
    END IF;

    IF p_aprobar THEN
        IF NOT EXISTS (SELECT 1 FROM storage.objects o
           WHERE o.bucket_id='vouchers-separacion-private' AND o.name=v_clave_archivo
             AND o.archived_at IS NULL AND o.is_delete_marker=false) THEN
            RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|El comprobante ya no existe en Storage.';
        END IF;
        IF v_vencimiento<=now() THEN
            RAISE EXCEPTION 'RESERVA_INVALIDA|La reserva ya vencio; requiere gestion comercial.';
        END IF;
        SELECT id_estado_voucher INTO STRICT v_estado_voucher_nuevo
          FROM public.cfg_estados_voucher WHERE codigo='APROBADO' AND activo=true;
        SELECT id_estado_pago INTO STRICT v_estado_pago_nuevo
          FROM public.cfg_estados_pago WHERE codigo='CONFIRMADO' AND activo=true;
        SELECT id_estado_reserva INTO STRICT v_estado_reserva_nuevo
          FROM public.cfg_estados_reserva WHERE codigo='VIGENTE' AND activo=true;

        UPDATE public.pag_vouchers
           SET id_estado_voucher=v_estado_voucher_nuevo,
               fecha_validacion=now(),id_usuario_validacion=p_actor,
               observaciones_validacion=nullif(btrim(p_observaciones),''),
               fecha_actualizacion=now()
         WHERE id_voucher=p_id_voucher;
        UPDATE public.pag_pagos
           SET id_estado_pago=v_estado_pago_nuevo,
               fecha_confirmacion=now(),id_usuario_confirmacion=p_actor,
               fecha_actualizacion=now()
         WHERE id_pago=v_pago;
        UPDATE public.ven_reservas
           SET id_estado_reserva=v_estado_reserva_nuevo,fecha_actualizacion=now()
         WHERE id_reserva=v_reserva;
        RETURN jsonb_build_object('success',true,'id_voucher',p_id_voucher,
          'id_reserva',v_reserva,'estado_voucher','APROBADO',
          'estado_pago','CONFIRMADO','estado_reserva','VIGENTE',
          'message','Pago confirmado y reserva vigente.');
    END IF;

    SELECT id_estado_voucher INTO STRICT v_estado_voucher_nuevo
      FROM public.cfg_estados_voucher WHERE codigo='RECHAZADO' AND activo=true;
    SELECT id_estado_pago INTO STRICT v_estado_pago_nuevo
      FROM public.cfg_estados_pago WHERE codigo='ANULADO' AND activo=true;
    SELECT id_estado_reserva INTO STRICT v_estado_reserva_nuevo
      FROM public.cfg_estados_reserva WHERE codigo='CANCELADA' AND activo=true;
    SELECT id_estado_lote INTO STRICT v_estado_lote_nuevo
      FROM public.cfg_estados_lote WHERE codigo='DISPONIBLE' AND activo=true;

    UPDATE public.pag_vouchers
       SET id_estado_voucher=v_estado_voucher_nuevo,
           fecha_validacion=now(),id_usuario_validacion=p_actor,
           motivo_rechazo=btrim(p_motivo),
           observaciones_validacion=nullif(btrim(p_observaciones),''),
           fecha_actualizacion=now()
     WHERE id_voucher=p_id_voucher;
    UPDATE public.pag_pagos
       SET id_estado_pago=v_estado_pago_nuevo,
           fecha_anulacion=now(),id_usuario_anulacion=p_actor,
           motivo_anulacion=btrim(p_motivo),fecha_actualizacion=now()
     WHERE id_pago=v_pago;
    UPDATE public.ven_reservas
       SET id_estado_reserva=v_estado_reserva_nuevo,fecha_actualizacion=now()
     WHERE id_reserva=v_reserva;
    UPDATE public.inm_lotes
       SET id_estado_lote=v_estado_lote_nuevo,fecha_actualizacion=now()
     WHERE id_lote=v_lote;
    INSERT INTO public.inm_lotes_historial_estado (
        id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario
    ) VALUES (
        v_lote,v_estado_lote_anterior,v_estado_lote_nuevo,
        'Voucher rechazado - separacion '||v_reserva||': '||left(btrim(p_motivo),150),
        now(),p_actor
    );
    RETURN jsonb_build_object('success',true,'id_voucher',p_id_voucher,
      'id_reserva',v_reserva,'estado_voucher','RECHAZADO',
      'estado_pago','ANULADO','estado_reserva','CANCELADA',
      'estado_lote','DISPONIBLE','message','Pago anulado y reserva cancelada.');
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_listar_comprobantes_separacion_v2(p_actor bigint, p_reserva bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_grupo uuid;
BEGIN
 IF NOT public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,p_reserva) THEN RAISE EXCEPTION 'DENEGADO|No autorizado para consultar esta separación.'; END IF;
 SELECT id_grupo INTO v_grupo FROM public.ven_separaciones_grupo_lotes_v1 WHERE id_reserva=p_reserva;
 RETURN jsonb_build_object('agrupada',v_grupo IS NOT NULL,'items',coalesce((
 SELECT jsonb_agg(jsonb_build_object('idVoucher',vo.id_voucher,'nombreArchivo',vo.nombre_archivo_original,'tipoMime',vo.tipo_mime,
 'montoAbono',pg.monto,'montoLote',CASE WHEN v_grupo IS NULL THEN pg.monto ELSE coalesce(d.monto,0) END,
 'metodo',met.nombre,'estado',CASE WHEN ev.codigo='PENDIENTE' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=vo.id_voucher AND o.subsanado_en IS NULL) THEN 'OBSERVADO' ELSE ev.codigo END,'motivo',coalesce((SELECT o.motivo FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=vo.id_voucher),vo.motivo_rechazo)) ORDER BY pg.id_pago,vo.numero_version DESC)
 FROM public.pag_pagos pg JOIN public.pag_vouchers vo USING(id_pago)
 JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
 JOIN public.cfg_metodos_pago met USING(id_metodo_pago)
 LEFT JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago)
 LEFT JOIN public.pag_separaciones_grupo_distribucion_v1 d ON d.id_pago=pg.id_pago AND d.id_reserva=p_reserva
 WHERE vo.activo AND ((v_grupo IS NULL AND a.id_grupo IS NULL AND pg.id_reserva=p_reserva) OR a.id_grupo=v_grupo)
 ),'[]'::jsonb));
END; $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v3(p_actor bigint, p_estado character varying, p_busqueda character varying, p_pagina integer, p_tamano integer, p_metodo character varying, p_desde date, p_hasta date DEFAULT NULL::date, p_proyecto bigint DEFAULT NULL::bigint, p_cuenta bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_total bigint;
    v_items jsonb;
    v_pagina integer := coalesce(p_pagina,1);
    v_tamano integer := coalesce(p_tamano,20);
    v_estado varchar := coalesce(nullif(btrim(p_estado),''),'TODOS');
    v_busqueda text := coalesce(nullif(btrim(p_busqueda),''),'');
BEGIN
    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor, 'finance.view'::varchar),false) THEN
        RAISE EXCEPTION 'DENEGADO|No tiene autorizacion para consultar Finanzas.';
    END IF;
    IF v_pagina<1 OR v_pagina>100000 OR v_tamano<1 OR v_tamano>100 OR length(v_busqueda)>120
       OR v_estado NOT IN ('TODOS','PENDIENTE','APROBADO','RECHAZADO') THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes invalidos.';
    END IF;

IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de método o fechas inválidos.'; END IF;
    SELECT count(*) INTO v_total
      FROM public.pag_vouchers v
      JOIN public.pag_pagos p ON p.id_pago=v.id_pago AND p.id_reserva IS NOT NULL
      JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
      JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
      JOIN public.core_personas per ON per.id_persona=r.id_persona
      JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
     WHERE (v_estado='TODOS' OR ev.codigo=v_estado)
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
 AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta)

       AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
            OR p.codigo ILIKE '%'||v_busqueda||'%'
            OR r.codigo ILIKE '%'||v_busqueda||'%'
            OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
            OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%');

    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id_voucher DESC),'[]'::jsonb)
      INTO v_items
    FROM (
        SELECT (SELECT a.id_grupo::text FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AS id_grupo,
    (SELECT string_agg(l2.codigo, ', ' ORDER BY l2.codigo) FROM public.pag_separaciones_grupo_abonos_v1 a JOIN public.ven_separaciones_grupo_lotes_v1 g USING(id_grupo) JOIN public.ven_reservas r2 USING(id_reserva) JOIN public.inm_lotes l2 ON l2.id_lote=r2.id_lote WHERE a.id_pago=p.id_pago) AS lotes_grupo, v.id_voucher,v.codigo codigo_voucher,ev.codigo estado_voucher,
               ev.nombre nombre_estado_voucher,v.nombre_archivo_original nombre_archivo,
               v.clave_archivo,v.tipo_mime,v.tamanio_bytes,v.fecha_carga,
               p.id_pago,p.codigo codigo_pago,ep.codigo estado_pago,p.monto,
               mp.codigo metodo_pago,mp.nombre nombre_metodo_pago,p.numero_operacion,p.id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
               r.id_reserva,r.codigo codigo_reserva,r.fecha_reserva,r.fecha_vencimiento,
               r.id_lote,l.codigo codigo_lote,pr.nombre AS proyecto,r.id_persona,
               btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) nombre_cliente,
               (SELECT d.numero_documento FROM public.core_personas_documentos d
                WHERE d.id_persona=r.id_persona AND d.activo=true
                ORDER BY d.principal DESC,d.id_persona_documento DESC LIMIT 1) documento_cliente,
               v.fecha_validacion,v.motivo_rechazo,v.observaciones_validacion,v.activo,
 (ev.codigo='PENDIENTE' AND v.activo AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=v.id_voucher AND o.subsanado_en IS NULL)) AS observado,
 (SELECT o.motivo FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=v.id_voucher) AS motivo_observacion
          FROM public.pag_vouchers v
          JOIN public.pag_pagos p ON p.id_pago=v.id_pago AND p.id_reserva IS NOT NULL
          JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
          JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
          JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
          JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
          JOIN public.core_personas per ON per.id_persona=r.id_persona
          JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
         WHERE (v_estado='TODOS' OR ev.codigo=v_estado)
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
 AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta)

           AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
                OR p.codigo ILIKE '%'||v_busqueda||'%'
                OR r.codigo ILIKE '%'||v_busqueda||'%'
                OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
                OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%')
         ORDER BY v.id_voucher DESC
         LIMIT v_tamano OFFSET (v_pagina-1)*v_tamano
    ) x;

    RETURN jsonb_build_object('cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',v_pagina,
                               'tamano',v_tamano,'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer));
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_crm_estado_visible_operacion_v1(p_actor bigint,p_tipo text,p_id bigint,p_estado text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path TO 'pg_catalog','public','pg_temp' AS $fn$
DECLARE v_motivo text; v_estado text:=p_estado;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false) THEN
  RAISE EXCEPTION 'DENEGADO|Consulta comercial no autorizada.';
 END IF;
 IF p_tipo='VENTA' THEN
  IF NOT public.fn_crm_puede_consultar_venta_v1(p_actor,p_id) THEN RETURN '{}'::jsonb; END IF;
  IF p_estado='ANULADA' THEN
   SELECT r.motivo INTO v_motivo FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r WHERE r.id_venta=p_id;
   IF FOUND THEN v_estado:='RECHAZADA'; END IF;
  ELSIF p_estado IN ('PENDIENTE','CONTRATADA') THEN
   SELECT o.motivo INTO v_motivo FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(p_id) o ORDER BY o.fecha DESC,o.id_observacion DESC LIMIT 1;
   IF FOUND THEN v_estado:='OBSERVADA'; END IF;
  END IF;
 ELSIF p_tipo='SEPARACION' THEN
  IF NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false) OR public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,p_id)) THEN RETURN '{}'::jsonb; END IF;
  IF p_estado='PENDIENTE' THEN
   SELECT o.motivo INTO v_motivo FROM sgi_finanzas_privado.separacion_observaciones_v1 o JOIN public.pag_vouchers v USING(id_voucher) JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
   JOIN public.ven_reservas r ON r.id_reserva=o.id_reserva WHERE o.id_reserva=p_id AND o.subsanado_en IS NULL AND v.activo AND e.codigo='PENDIENTE' AND r.fecha_vencimiento>now() ORDER BY o.fecha DESC LIMIT 1;
   IF FOUND THEN v_estado:='OBSERVADA'; END IF;
  ELSIF p_estado='REQUIERE_REVISION' THEN
   v_estado:='OBSERVADA';
   SELECT v.motivo_rechazo INTO v_motivo FROM public.ven_separaciones_grupo_lotes_v1 gl JOIN public.pag_separaciones_grupo_abonos_v1 ga USING(id_grupo) JOIN public.pag_vouchers v USING(id_pago) JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
   WHERE gl.id_reserva=p_id AND v.activo AND ev.codigo='RECHAZADO' ORDER BY v.fecha_validacion DESC NULLS LAST,v.id_voucher DESC LIMIT 1;
  ELSIF p_estado='CANCELADA' THEN
   SELECT v.motivo_rechazo INTO v_motivo FROM public.pag_pagos p JOIN public.pag_vouchers v USING(id_pago) JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) JOIN public.cfg_estados_pago ep USING(id_estado_pago)
   JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
   WHERE p.id_reserva=p_id AND v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL
   AND EXISTS(SELECT 1 FROM public.inm_lotes_historial_estado h WHERE h.id_lote=r.id_lote AND h.fecha_cambio=v.fecha_validacion AND h.motivo LIKE 'Voucher rechazado - separacion '||p_id||':%')
   AND NOT EXISTS(SELECT 1 FROM public.pag_pagos pp JOIN public.cfg_estados_pago ee USING(id_estado_pago) WHERE pp.id_reserva=p_id AND ee.codigo='CONFIRMADO')
   AND NOT EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.id_reserva=p_id AND s.estado='EJECUTADA')
   ORDER BY v.fecha_validacion DESC NULLS LAST,v.id_voucher DESC LIMIT 1;
   IF FOUND THEN v_estado:='RECHAZADA'; END IF;
  END IF;
 ELSE RETURN '{}'::jsonb; END IF;
 RETURN jsonb_build_object('estado_visible',v_estado,'motivo_observacion',v_motivo);
END;
$fn$;
REVOKE ALL ON FUNCTION public.fn_crm_estado_visible_operacion_v1(bigint,text,bigint,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.fn_crm_estado_visible_operacion_v1(bigint,text,bigint,text) TO sgi_backend_user,sigi_app_user,service_role;




CREATE OR REPLACE FUNCTION public.sp_crm_avisos_comerciales_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 IF NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false) OR (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false))) THEN
 RAISE EXCEPTION 'DENEGADO|Se requiere sales.view.'; END IF;
 RETURN (
 WITH actor AS (
  SELECT u.id_usuario,u.id_persona,a.id_asesor
  FROM public.seg_usuarios u JOIN public.cfg_estados_usuario eu USING(id_estado_usuario)
  LEFT JOIN public.com_asesores a ON a.id_persona=u.id_persona AND a.fecha_inicio<=CURRENT_DATE AND (a.fecha_fin IS NULL OR a.fecha_fin>=CURRENT_DATE)
    AND EXISTS(SELECT 1 FROM public.cfg_estados_asesor ea WHERE ea.id_estado_asesor=a.id_estado_asesor AND ea.activo AND ea.permite_operar)
  WHERE u.id_usuario=p_actor AND eu.codigo='ACTIVO'
 ), cierres AS (
  SELECT s.id_solicitud,s.tipo_operacion,s.id_venta,s.id_reserva,coalesce(z.fecha_cierre,s.fecha_ejecucion) fecha,
    coalesce(v.codigo,r.codigo) operacion,coalesce(v.id_lote,r.id_lote) id_lote,
    coalesce(titular.id_persona,r.id_persona) id_cliente_persona,
    (coalesce(z.liberar_lote,false) OR EXISTS(SELECT 1 FROM public.crm_anulaciones_historial h WHERE h.id_solicitud=s.id_solicitud
      AND h.evento='ANULACION_EJECUTADA' AND h.estados_despues->>'estadoLote'='DISPONIBLE')) libera
  FROM public.crm_solicitudes_anulacion s
  LEFT JOIN public.crm_anulaciones_regularizacion z USING(id_solicitud)
  LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
  LEFT JOIN public.ven_reservas r ON r.id_reserva=coalesce(s.id_reserva,v.id_reserva)
  LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
  WHERE s.estado='EJECUTADA' AND coalesce(z.fecha_cierre,s.fecha_ejecucion)>=now()-interval '30 days'
 ), liberados AS (
  SELECT DISTINCT ON (c.id_lote) c.id_solicitud,c.fecha,l.codigo lote,pr.nombre proyecto
  FROM cierres c JOIN public.inm_lotes l ON l.id_lote=c.id_lote
  JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
  JOIN public.cfg_estados_lote el USING(id_estado_lote)
  WHERE el.codigo='DISPONIBLE' AND l.activo
  AND (SELECT max(h.fecha_cambio) FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.id_estado_nuevo=l.id_estado_lote)=c.fecha
  AND (c.libera OR EXISTS(SELECT 1 FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.fecha_cambio=c.fecha AND h.id_estado_nuevo=l.id_estado_lote AND h.id_estado_anterior IS DISTINCT FROM h.id_estado_nuevo))
  ORDER BY c.id_lote,c.fecha DESC,c.id_solicitud DESC
 ), avisos AS (
  SELECT 'reserva:'||n.id_notificacion id,n.titulo::text titulo,n.mensaje::text mensaje,n.fecha_generacion fecha,n.url_destino::text ruta
  FROM public.not_notificaciones n JOIN public.cfg_tipos_notificacion t USING(id_tipo_notificacion)
  JOIN actor a ON a.id_persona=n.id_persona
  WHERE n.activo AND n.referencia_modulo='CRM' AND ((t.codigo='RESERVA_VENCIDA' AND n.referencia_entidad='RESERVA') OR (t.codigo='GENERAL' AND n.referencia_entidad='CAMBIO_RESERVA'))
  AND (n.fecha_expiracion IS NULL OR n.fecha_expiracion>now())
  UNION
  SELECT 'lote-liberado:'||l.id_solicitud,'Lote disponible nuevamente',
   'El lote '||l.lote||' del proyecto '||l.proyecto||' se encuentra disponible nuevamente para su comercialización.',l.fecha,'/plano'
  FROM liberados l WHERE EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'lots.view'::varchar),false)
  UNION
  SELECT 'cliente-anulado:'||c.id_solicitud,'Operación de cliente anulada',
   'La operación '||c.operacion||' de tu cliente fue anulada. Consulta el expediente ANU-'||lpad(c.id_solicitud::text,6,'0')||'.',c.fecha,
   CASE WHEN public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,c.tipo_operacion,coalesce(c.id_venta,c.id_reserva))
     THEN '/anulaciones?expediente='||c.id_solicitud ELSE '/ventas' END
  FROM cierres c JOIN public.inm_lotes l ON l.id_lote=c.id_lote
  WHERE EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL AND (
   (c.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.com_ventas_asesores va WHERE va.id_venta=c.id_venta AND va.id_asesor=a.id_asesor AND va.es_principal))
   OR (c.tipo_operacion='SEPARACION' AND EXISTS(
     SELECT 1 FROM public.crm_prospectos pro
     JOIN public.crm_prospectos_intereses i ON i.id_prospecto=pro.id_prospecto AND i.id_proyecto=l.id_proyecto AND i.activo
     JOIN public.com_asignaciones_prospecto ap ON ap.id_prospecto=pro.id_prospecto AND ap.id_asesor=a.id_asesor
     WHERE pro.id_persona=c.id_cliente_persona AND ap.fecha_fin IS NULL AND ap.fecha_asignacion<=c.fecha
       AND public.fn_crm_puede_consultar_prospecto(p_actor,pro.id_prospecto)
   ))
  ))
  UNION
  SELECT 'venta-observada:'||o.id_observacion,'Comprobante de venta observado',
   v.codigo||' · Motivo: '||o.motivo,o.fecha,'/ventas?tab=subsanaciones&operacion=VENTA-'||v.id_venta
  FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta)
  CROSS JOIN LATERAL sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta) o
  WHERE e.codigo IN ('PENDIENTE','CONTRATADA') AND public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
    AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
      OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=v.id_venta AND va.es_principal))
  UNION
  SELECT 'venta-subsanada:'||s.id_carga,'Subsanación de venta recibida',
    v.codigo||' · Comprobante corregido, pendiente de nueva revisión.',s.finalizado_en,'/finanzas'
  FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
  JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_venta e USING(id_estado_venta)
  JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=s.id_comprobante_resultado
  WHERE s.finalizado_en IS NOT NULL AND c.estado_revision='PENDIENTE' AND e.codigo IN ('PENDIENTE','CONTRATADA')
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
    AND EXISTS(SELECT 1 FROM actor) AND s.id_actor<>p_actor
  UNION
  SELECT 'sep-observada:'||o.id_voucher,'Separación observada',r.codigo||' · Motivo: '||o.motivo,o.fecha,'/ventas?tab=subsanaciones&operacion=SEPARACION-'||r.id_reserva
  FROM sgi_finanzas_privado.separacion_observaciones_v1 o JOIN public.ven_reservas r USING(id_reserva) JOIN public.cfg_estados_reserva er USING(id_estado_reserva) JOIN public.pag_vouchers v USING(id_voucher) JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
  WHERE o.subsanado_en IS NULL AND er.codigo='PENDIENTE' AND r.fecha_vencimiento>now() AND v.activo AND e.codigo='PENDIENTE'
    AND public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,r.id_reserva) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
  UNION
  SELECT 'sep-subsanada:'||o.id_voucher_nuevo,'Subsanación de separación recibida',r.codigo||' · Nuevo comprobante pendiente de revisión.',o.subsanado_en,'/finanzas'
  FROM sgi_finanzas_privado.separacion_observaciones_v1 o JOIN public.ven_reservas r USING(id_reserva) JOIN public.pag_vouchers v ON v.id_voucher=o.id_voucher_nuevo JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
  WHERE o.subsanado_en IS NOT NULL AND v.activo AND e.codigo='PENDIENTE'
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) AND EXISTS(SELECT 1 FROM actor) AND v.id_usuario_carga<>p_actor
  UNION
  SELECT 'sep-grupo-observada:'||v.id_voucher,'Abono de separación observado',r.codigo||' · Motivo: '||coalesce(v.motivo_rechazo,'Consulta el abono.'),v.fecha_validacion,'/ventas?tab=subsanaciones&operacion=SEPARACION-'||rep.id_reserva
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher e USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago) JOIN public.ven_separaciones_grupo_v1 g USING(id_grupo)
  JOIN LATERAL (SELECT min(gl.id_reserva) id_reserva FROM public.ven_separaciones_grupo_lotes_v1 gl WHERE gl.id_grupo=g.id_grupo) rep ON true
  JOIN public.ven_reservas r ON r.id_reserva=rep.id_reserva
  WHERE v.activo AND e.codigo='RECHAZADO' AND g.estado='REQUIERE_REVISION'
    AND public.fn_crm_puede_ver_comprobantes_separacion_v2(p_actor,r.id_reserva) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
  UNION
  SELECT 'sep-grupo-subsanada:'||v.id_voucher,'Subsanación de abono recibida',r.codigo||' · Nuevo comprobante pendiente de revisión.',v.fecha_carga,'/finanzas'
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher e USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago) JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
  WHERE v.activo AND e.codigo='PENDIENTE' AND v.numero_version>1
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false) AND EXISTS(SELECT 1 FROM actor) AND v.id_usuario_carga<>p_actor
  UNION
  SELECT 'venta-rechazada:'||r.id_venta,'Venta rechazada definitivamente',v.codigo||' · Motivo: '||r.motivo,r.fecha,'/ventas'
  FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r JOIN public.ven_ventas v USING(id_venta)
  WHERE r.fecha>=now()-interval '30 days' AND public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
   AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
    OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=v.id_venta AND va.es_principal))
  UNION
  SELECT 'lote-rechazo:'||r.id_venta,'Lote disponible nuevamente','El lote '||l.codigo||' del proyecto '||pr.nombre||' está disponible nuevamente.',r.fecha,'/plano'
  FROM sgi_finanzas_privado.ventas_rechazos_definitivos_v1 r JOIN public.ven_ventas v USING(id_venta) JOIN public.inm_lotes l USING(id_lote)
  JOIN public.cfg_estados_lote e USING(id_estado_lote) JOIN public.inm_proyectos pr USING(id_proyecto)
  WHERE r.fecha>=now()-interval '30 days' AND l.activo AND e.codigo='DISPONIBLE'
   AND EXISTS(SELECT 1 FROM actor a WHERE a.id_asesor IS NOT NULL) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'lots.view'::varchar),false)
   AND (SELECT max(h.fecha_cambio) FROM public.inm_lotes_historial_estado h WHERE h.id_lote=l.id_lote AND h.id_estado_nuevo=l.id_estado_lote)=r.fecha
  UNION
  SELECT 'cuota-rechazada:'||v.id_voucher,'Pago de cuota rechazado',
    ve.codigo||' · Motivo: '||coalesce(v.motivo_rechazo,'Consulte el comprobante.'),v.fecha_validacion,'/financiamiento'
  FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
  JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago)
  JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
  WHERE v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO' AND p.id_plan_pago IS NOT NULL AND p.id_reserva IS NULL
    AND v.fecha_validacion>=now()-interval '30 days'
    AND public.fn_crm_puede_consultar_venta_v1(p_actor,ve.id_venta)
    AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.scope_all'::varchar),false)
      OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=ve.id_venta AND va.es_principal))
 )
 SELECT jsonb_build_object('items',coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id),'[]'::jsonb))
 FROM (SELECT * FROM avisos ORDER BY fecha DESC,id LIMIT 100) x
 );
END; $function$;
COMMIT;
