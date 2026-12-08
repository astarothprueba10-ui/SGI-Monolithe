-- 273: subsanar datos bancarios de separación manteniendo el pago y la reserva originales.
BEGIN;
CREATE OR REPLACE FUNCTION public.sp_crm_subsanar_abono_sep_v1(p_actor bigint, p_reserva bigint, p_voucher bigint, p_archivo jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE ctx jsonb;g uuid;pid bigint;vid bigint;version integer; ruta text;mime text;ext text;huella text;nombre text;tam bigint;evento bigint; cuenta bigint; fecha date; ref text; anterior record; conservar boolean; metodo text;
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
 SELECT p.id_moneda,p.id_metodo_pago,p.id_cuenta_declarada,p.fecha_operacion,p.numero_operacion,mp.codigo metodo INTO STRICT anterior FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago) WHERE p.id_pago=pid;
 IF coalesce(p_archivo->>'idCuentaFinanciera','') !~ '^[1-9][0-9]{0,17}$' OR coalesce(p_archivo->>'fechaOperacion','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Indique cuenta receptora y fecha de operación.'; END IF;
 cuenta:=(p_archivo->>'idCuentaFinanciera')::bigint; fecha:=(p_archivo->>'fechaOperacion')::date; ref:=nullif(btrim(p_archivo->>'numeroOperacion'),''); metodo:=anterior.metodo;
 IF fecha NOT BETWEEN DATE '2000-01-01' AND (now() AT TIME ZONE 'America/Lima')::date OR (metodo<>'EFECTIVO' AND (ref IS NULL OR length(ref) NOT BETWEEN 4 AND 80)) OR (metodo='EFECTIVO' AND ref IS NOT NULL) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Fecha o referencia inválida.'; END IF;
 PERFORM sgi_finanzas_privado.fn_fin_validar_cuenta_declarada_v3(cuenta,anterior.id_moneda,anterior.id_metodo_pago);
 conservar:=coalesce((p_archivo->>'conservarComprobante')::boolean,false);
 IF conservar THEN
  SELECT v.clave_archivo,v.tipo_mime,lower(v.hash_sha256),v.nombre_archivo_original,v.tamanio_bytes INTO ruta,mime,huella,nombre,tam FROM public.pag_vouchers v WHERE v.id_voucher=p_voucher AND v.id_pago=pid AND v.activo;
  IF ruta IS NULL OR mime NOT IN ('application/pdf','image/jpeg','image/png','image/webp') OR tam IS NULL OR tam NOT BETWEEN 1 AND 5242880 OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-separacion-private' AND o.name=ruta AND o.archived_at IS NULL AND NOT o.is_delete_marker AND lower(o.metadata->>'mimetype')=mime AND (o.metadata->>'size')::bigint=tam) THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Adjunte un comprobante verificable.'; END IF;
 ELSE
 ruta:=p_archivo->>'claveArchivo';mime:=p_archivo->>'tipoMime';huella:=lower(p_archivo->>'hashSha256');nombre:=btrim(p_archivo->>'nombreArchivo');
 ext:=CASE mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' WHEN 'image/webp' THEN 'webp' END;
 IF ext IS NULL OR ruta IS NULL OR ruta!~('^separaciones/p-'||(ctx->>'idProspecto')||'/l-'||(ctx->>'idLote')||'/[0-9a-fA-F-]{36}[.]'||ext||'$')
 OR huella IS NULL OR huella!~'^[0-9a-f]{64}$' OR nombre IS NULL OR length(nombre) NOT BETWEEN 1 AND 255 OR nombre~'[[:cntrl:]]'
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Comprobante inválido.'; END IF;
 SELECT (metadata->>'size')::bigint INTO tam FROM storage.objects WHERE bucket_id='vouchers-separacion-private' AND name=ruta AND archived_at IS NULL AND NOT is_delete_marker AND lower(metadata->>'mimetype')=mime;
 IF tam IS NULL OR tam NOT BETWEEN 1 AND 5242880 OR tam IS DISTINCT FROM (p_archivo->>'tamanioBytes')::bigint THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Comprobante no disponible.'; END IF;
 END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('separacion-acumulada-abonos-v1',154));
 IF ref IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE p.id_pago<>pid AND ep.codigo IN ('REGISTRADO','CONFIRMADO') AND p.id_metodo_pago=anterior.id_metodo_pago AND (p.id_cuenta_declarada=cuenta OR p.id_cuenta_declarada IS NULL) AND lower(btrim(p.numero_operacion))=lower(ref)) THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|La referencia ya pertenece a otro pago.'; END IF;
 IF EXISTS(SELECT 1 FROM public.pag_vouchers WHERE (clave_archivo=ruta OR lower(hash_sha256)=huella) AND id_pago<>pid) OR (NOT conservar AND EXISTS(SELECT 1 FROM public.pag_vouchers WHERE clave_archivo=ruta)) THEN RAISE EXCEPTION 'ARCHIVO_DUPLICADO|El comprobante ya fue registrado.'; END IF;
 SELECT coalesce(max(numero_version),0)+1 INTO version FROM public.pag_vouchers WHERE id_pago=pid;
 UPDATE public.pag_vouchers SET activo=false,fecha_actualizacion=now() WHERE id_voucher=p_voucher;
 vid:=nextval(pg_get_serial_sequence('public.pag_vouchers','id_voucher'));
 INSERT INTO public.pag_vouchers(id_voucher,id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,clave_archivo,tipo_mime,tamanio_bytes,hash_sha256,fecha_carga,id_usuario_carga,activo) OVERRIDING SYSTEM VALUE
 VALUES(vid,pid,(SELECT id_estado_voucher FROM public.cfg_estados_voucher WHERE codigo='PENDIENTE' AND activo),'VOU-SEP-'||vid,version,nombre,ruta,mime,tam,huella,now(),p_actor,true);
 UPDATE public.pag_pagos SET id_estado_pago=(SELECT id_estado_pago FROM public.cfg_estados_pago WHERE codigo='REGISTRADO' AND activo),
 fecha_anulacion=NULL,id_usuario_anulacion=NULL,motivo_anulacion=NULL,fecha_actualizacion=now(),
 id_cuenta_declarada=cuenta,fecha_operacion=CASE WHEN (anterior.fecha_operacion AT TIME ZONE 'America/Lima')::date=fecha THEN anterior.fecha_operacion ELSE fecha::timestamp AT TIME ZONE 'America/Lima' END,numero_operacion=ref WHERE id_pago=pid;
 IF g IS NULL THEN
  UPDATE sgi_finanzas_privado.separacion_observaciones_v1 SET id_voucher_nuevo=vid,subsanado_en=now() WHERE id_voucher=p_voucher AND subsanado_en IS NULL;
  IF NOT FOUND THEN RAISE EXCEPTION 'OPERACION_INVALIDA|Observación ya resuelta.'; END IF;
 END IF;
 -- El grupo sigue retenido hasta una nueva aprobación; no se amplía su vigencia.
 SELECT public.sp_registrar_auditoria(p_actor,'CRM'::varchar,'SUBSANACION_ABONO_SEPARACION'::varchar,(CASE WHEN g IS NULL THEN 'SEPARACION' ELSE 'SEPARACION_GRUPO' END)::varchar,coalesce(g::text,p_reserva::text)::varchar,'EXITOSO'::varchar,'Nueva versión de comprobante rechazado'::varchar,jsonb_build_object('idPago',pid,'voucherAnterior',p_voucher,'voucherNuevo',vid,'version',version,'datosAnteriores',jsonb_build_object('idCuenta',anterior.id_cuenta_declarada,'fechaOperacion',anterior.fecha_operacion,'numeroOperacion',anterior.numero_operacion),'datosNuevos',jsonb_build_object('idCuenta',cuenta,'fechaOperacion',fecha,'numeroOperacion',ref),'conservarComprobante',conservar)) INTO evento;
 IF evento IS NULL THEN RAISE EXCEPTION 'AUDITORIA_FALLIDA|No se registró auditoría.'; END IF;
 RETURN jsonb_build_object('success',true,'idPago',pid,'idVoucher',vid,'version',version);
END; $function$;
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
 'metodo',met.nombre,'codigoMetodo',met.codigo,'idCuentaDeclarada',pg.id_cuenta_declarada,'fechaOperacion',(pg.fecha_operacion AT TIME ZONE 'America/Lima')::date,'numeroOperacion',pg.numero_operacion,'estado',CASE WHEN ev.codigo='PENDIENTE' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=vo.id_voucher AND o.subsanado_en IS NULL) THEN 'OBSERVADO' ELSE ev.codigo END,'motivo',coalesce((SELECT o.motivo FROM sgi_finanzas_privado.separacion_observaciones_v1 o WHERE o.id_voucher=vo.id_voucher AND o.subsanado_en IS NULL),vo.motivo_rechazo)) ORDER BY pg.id_pago,vo.numero_version DESC)
 FROM public.pag_pagos pg JOIN public.pag_vouchers vo USING(id_pago)
 JOIN public.cfg_estados_voucher ev USING(id_estado_voucher)
 JOIN public.cfg_metodos_pago met USING(id_metodo_pago)
 LEFT JOIN public.pag_separaciones_grupo_abonos_v1 a USING(id_pago)
 LEFT JOIN public.pag_separaciones_grupo_distribucion_v1 d ON d.id_pago=pg.id_pago AND d.id_reserva=p_reserva
 WHERE vo.activo AND ((v_grupo IS NULL AND a.id_grupo IS NULL AND pg.id_reserva=p_reserva) OR a.id_grupo=v_grupo)
 ),'[]'::jsonb));
END; $function$;
COMMIT;
