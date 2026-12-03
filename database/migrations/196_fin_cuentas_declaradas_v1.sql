-- 196: Cuenta receptora declarada. Sin cambios a registros anteriores.
BEGIN;
ALTER TABLE public.pag_pagos ADD COLUMN id_cuenta_declarada bigint REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera);
ALTER TABLE public.ven_ventas_medios_pago ADD COLUMN id_cuenta_declarada bigint REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera);
CREATE FUNCTION sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p_pago bigint) RETURNS bigint LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT coalesce((SELECT fm.id_cuenta_financiera FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p_pago AND e.codigo='CONFIRMADO' ORDER BY fm.id_movimiento DESC LIMIT 1),(SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota c USING(id_carga) WHERE c.id_pago=p_pago),(SELECT p.id_cuenta_declarada FROM public.pag_pagos p WHERE p.id_pago=p_pago));
$$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(p_cuenta bigint) RETURNS text LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$ SELECT nombre::text FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta; $$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3() RETURNS jsonb LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$ SELECT coalesce(jsonb_agg(jsonb_build_object('id',id_cuenta_financiera,'nombre',nombre) ORDER BY nombre),'[]'::jsonb) FROM public.fin_cuentas_financieras WHERE codigo NOT ILIKE 'DEMO-%'; $$;
CREATE FUNCTION sgi_finanzas_privado.sp_crm_cuentas_receptoras_v1(p_actor bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere permiso comercial.'; END IF;
 RETURN jsonb_build_object('puedeConfigurar',false,'categorias','[]'::jsonb,'cuentas',coalesce((SELECT jsonb_agg(jsonb_build_object('idCuenta',c.id_cuenta_financiera,'codigo',c.codigo,'nombre',c.nombre,'tipo',t.codigo,'idMoneda',c.id_moneda,'moneda',m.codigo,'terminaEn',right(coalesce(c.numero_cuenta,''),4)) ORDER BY c.nombre) FROM public.fin_cuentas_financieras c JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera) JOIN public.cfg_monedas m USING(id_moneda) WHERE c.activo AND c.permite_ingresos AND c.fecha_cierre IS NULL AND c.codigo NOT ILIKE 'DEMO-%'),'[]'::jsonb));
END $$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_validar_cuenta_declarada_v3(p_cuenta bigint,p_moneda integer,p_metodo integer) RETURNS void LANGUAGE plpgsql SET search_path TO pg_catalog,public,pg_temp AS $$
BEGIN
 IF p_cuenta IS NULL OR p_cuenta<=0 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Seleccione una cuenta receptora.'; END IF;
 PERFORM 1 FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta FOR SHARE;
 IF NOT coalesce(sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(p_cuenta,p_moneda,p_metodo),false) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta incompatible con el método o moneda.'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.sp_crm_registrar_separacion_acumulada_v1(p_actor bigint, p_solicitud uuid, p_prospecto bigint, p_lotes jsonb, p_abonos jsonb, p_observaciones text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_proyecto bigint; v_persona bigint; v_lote bigint; v_principal bigint; v_ancla bigint;
 v_moneda integer; v_estado_reserva integer; v_estado_lote integer; v_estado_anterior integer;
 v_estado_pago integer; v_estado_voucher integer; v_metodo integer; v_exige boolean;
 v_reserva bigint; v_pago bigint; v_voucher bigint; v_evento bigint;
 v_total numeric:=0; v_pagado numeric:=0; v_monto numeric; v_restante numeric; v_asignar numeric;
 v_precio numeric; v_politica jsonb; v_etapas jsonb; v_contexto jsonb; v_req jsonb; v_resultado jsonb;
 v_existente record; v_item jsonb; v_abono jsonb; v_r record; v_size bigint; v_mime text; v_ext text; v_legacy jsonb;
 v_ref text; v_hash text; v_ruta text; v_nombre text; v_reservas jsonb:='[]'; v_abonos jsonb:='[]';
BEGIN
 IF p_actor IS NULL OR p_solicitud IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
 OR NOT coalesce(public.fn_crm_puede_consultar_prospecto(p_actor,p_prospecto),false)
 THEN RAISE EXCEPTION 'DENEGADO|No autorizado para registrar la separación.'; END IF;
 IF jsonb_typeof(p_lotes) IS DISTINCT FROM 'array' OR jsonb_typeof(p_abonos) IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Lotes y abonos obligatorios.'; END IF;
 IF jsonb_array_length(p_lotes) NOT BETWEEN 1 AND 20 OR jsonb_array_length(p_abonos) NOT BETWEEN 1 AND 20
 OR length(coalesce(p_observaciones,''))>500 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cantidad de lotes, abonos u observaciones inválidas.'; END IF;
 v_req:=jsonb_build_object('prospecto',p_prospecto,'lotes',p_lotes,'abonos',p_abonos,'observaciones',p_observaciones);
 PERFORM pg_advisory_xact_lock(hashtextextended(p_solicitud::text,154));
 SELECT * INTO v_existente FROM public.ven_separaciones_grupo_v1 WHERE id_grupo=p_solicitud;
 IF FOUND THEN
  IF v_existente.id_actor<>p_actor OR v_existente.solicitud IS DISTINCT FROM v_req THEN RAISE EXCEPTION 'OPERACION_INVALIDA|Solicitud reutilizada con otros datos.'; END IF;
  RETURN v_existente.resultado;
 END IF;
 IF (SELECT count(DISTINCT (x->>'idLote')::bigint) FROM jsonb_array_elements(p_lotes) x)<>jsonb_array_length(p_lotes)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Los lotes deben ser distintos.'; END IF;
 v_principal:=(p_lotes->0->>'idLote')::bigint;
 -- Bloquear todos los lotes en orden estable, antes de las políticas.
 PERFORM 1 FROM public.inm_lotes WHERE id_lote IN (SELECT (x->>'idLote')::bigint FROM jsonb_array_elements(p_lotes) x) ORDER BY id_lote FOR UPDATE;
 SELECT id_proyecto INTO v_proyecto FROM public.inm_lotes WHERE id_lote=v_principal;
 IF v_proyecto IS NULL OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_lotes) x LEFT JOIN public.inm_lotes l ON l.id_lote=(x->>'idLote')::bigint WHERE l.id_proyecto IS DISTINCT FROM v_proyecto)
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|Todos los lotes deben pertenecer al mismo proyecto.'; END IF;
 PERFORM 1 FROM public.cfg_fin_politica_activa WHERE id=1 FOR SHARE;
 PERFORM 1 FROM public.cfg_fin_politica_proyecto_activa WHERE id_proyecto=v_proyecto FOR SHARE;
 v_etapas:=public.sp_crm_etapas_operacion_v1(p_actor,p_prospecto,v_proyecto,false);
 SELECT id_moneda INTO STRICT v_moneda FROM public.cfg_monedas WHERE codigo='PEN' AND activo;
 SELECT id_estado_reserva INTO STRICT v_estado_reserva FROM public.cfg_estados_reserva WHERE codigo='PENDIENTE' AND activo;
 SELECT id_estado_lote INTO STRICT v_estado_lote FROM public.cfg_estados_lote WHERE codigo='RESERVADO' AND activo;
 SELECT id_estado_pago INTO STRICT v_estado_pago FROM public.cfg_estados_pago WHERE codigo='REGISTRADO' AND activo;
 SELECT id_estado_voucher INTO STRICT v_estado_voucher FROM public.cfg_estados_voucher WHERE codigo='PENDIENTE' AND activo;
 FOR v_item IN SELECT x FROM jsonb_array_elements(p_lotes) x LOOP
  v_lote:=(v_item->>'idLote')::bigint;
  v_contexto:=public.sp_crm_validar_preparacion_comprobante_v1(p_actor,p_prospecto,v_lote);
  v_persona:=(v_contexto->>'id_persona')::bigint;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(v_etapas) e CROSS JOIN LATERAL jsonb_array_elements(e->'idLotes') l WHERE (l#>>'{}')::bigint=v_lote)
  THEN RAISE EXCEPTION 'LOTE_NO_DISPONIBLE|Lote no comercializable.'; END IF;
  v_politica:=public.fn_fin_politica_lote_v2(v_lote);
  v_monto:=(v_politica->>'montoSeparacion')::numeric;
  SELECT precio INTO STRICT v_precio FROM public.inm_lotes_precios WHERE id_lote=v_lote AND id_moneda=v_moneda AND activo AND fecha_desde<=now() AND (fecha_hasta IS NULL OR fecha_hasta>now());
  IF v_monto IS NULL OR v_monto<=0 OR v_monto IS DISTINCT FROM (v_item->>'monto')::numeric
   OR (v_politica->>'idPolitica')::bigint IS DISTINCT FROM (v_item->>'idPolitica')::bigint
   OR v_precio IS DISTINCT FROM (v_item->>'precio')::numeric
  THEN RAISE EXCEPTION 'SEPARACION_MONTO_INVALIDO|Precio o política modificados; vuelva a consultar.'; END IF;
  v_total:=v_total+v_monto;
 END LOOP;
 -- Serializar huellas y referencias entre operaciones acumuladas.
 PERFORM pg_advisory_xact_lock(hashtextextended('separacion-acumulada-abonos-v1',154));
 IF (SELECT count(DISTINCT lower(x->>'hashSha256')) FROM jsonb_array_elements(p_abonos) x)<>jsonb_array_length(p_abonos)
 OR (SELECT count(DISTINCT x->>'claveArchivo') FROM jsonb_array_elements(p_abonos) x)<>jsonb_array_length(p_abonos)
 THEN RAISE EXCEPTION 'ARCHIVO_DUPLICADO|Comprobantes repetidos.'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_abonos) x WHERE nullif(btrim(x->>'numeroOperacion'),'') IS NOT NULL GROUP BY upper(btrim(x->>'numeroOperacion')) HAVING count(*)>1)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Referencia duplicada.'; END IF;
 FOR v_abono IN SELECT x FROM jsonb_array_elements(p_abonos) x LOOP
  v_monto:=(v_abono->>'monto')::numeric;
  v_ref:=nullif(btrim(v_abono->>'numeroOperacion'),'');
  v_hash:=lower(v_abono->>'hashSha256');v_ruta:=v_abono->>'claveArchivo';v_nombre:=btrim(v_abono->>'nombreArchivo');
  v_mime:=v_abono->>'tipoMime';
  SELECT id_metodo_pago,requiere_numero_operacion INTO v_metodo,v_exige FROM public.cfg_metodos_pago WHERE codigo=v_abono->>'metodoPago' AND activo;
   PERFORM sgi_finanzas_privado.fn_fin_validar_cuenta_declarada_v3((v_abono->>'idCuentaFinanciera')::bigint,v_moneda,v_metodo);
  v_ext:=CASE v_mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' WHEN 'image/webp' THEN 'webp' END;
  IF v_monto IS NULL OR v_monto<=0 OR v_monto<>round(v_monto,2) OR v_monto>v_total
   OR v_metodo IS NULL OR (v_exige AND v_ref IS NULL) OR length(coalesce(v_ref,''))>80
   OR v_nombre IS NULL OR v_nombre='' OR length(v_nombre)>255 OR v_nombre~'[[:cntrl:]]'
   OR v_hash IS NULL OR v_hash!~'^[0-9a-f]{64}$' OR v_ext IS NULL OR v_ruta IS NULL
   OR v_ruta!~('^separaciones/p-'||p_prospecto||'/l-'||v_principal||'/[0-9a-fA-F-]{36}[.]'||v_ext||'$')
  THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Datos de abono o comprobante inválidos.'; END IF;
  SELECT (o.metadata->>'size')::bigint INTO v_size FROM storage.objects o
   WHERE o.bucket_id='vouchers-separacion-private' AND o.name=v_ruta AND o.archived_at IS NULL AND NOT o.is_delete_marker AND lower(o.metadata->>'mimetype')=v_mime;
  IF v_size IS NULL OR v_size NOT BETWEEN 1 AND 5242880 OR v_size IS DISTINCT FROM (v_abono->>'tamanioBytes')::bigint
  THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Archivo o metadatos no válidos.'; END IF;
  IF EXISTS(SELECT 1 FROM public.pag_vouchers WHERE clave_archivo=v_ruta OR lower(hash_sha256)=v_hash)
  THEN RAISE EXCEPTION 'ARCHIVO_DUPLICADO|El comprobante ya se registró.'; END IF;
  v_pagado:=v_pagado+v_monto;
 END LOOP;
 IF v_pagado<>v_total THEN RAISE EXCEPTION 'SEPARACION_MONTO_INVALIDO|La suma de abonos debe ser igual al importe de separación.'; END IF;
 -- El caso individual de un solo abono conserva exactamente el contrato histórico.
 IF jsonb_array_length(p_lotes)=1 AND jsonb_array_length(p_abonos)=1 THEN
  v_abono:=p_abonos->0;
  v_legacy:=public.sp_crm_registrar_separacion_v2(p_actor,p_prospecto,v_principal,
   (v_abono->>'metodoPago')::varchar,nullif(btrim(v_abono->>'numeroOperacion'),'')::varchar,v_total,p_observaciones,
   (v_abono->>'claveArchivo')::varchar,(v_abono->>'nombreArchivo')::varchar,(v_abono->>'tipoMime')::varchar,
   (v_abono->>'tamanioBytes')::bigint,(v_abono->>'hashSha256')::varchar);
  UPDATE public.pag_pagos SET id_cuenta_declarada=(v_abono->>'idCuentaFinanciera')::bigint WHERE id_pago=(v_legacy->>'id_pago')::bigint;
  v_resultado:=jsonb_build_object('success',true,'idGrupo',p_solicitud,'total',v_total,
    'reservas',jsonb_build_array(jsonb_build_object('idReserva',v_legacy->'id_reserva','idLote',v_principal,'monto',v_total)),
    'abonos',jsonb_build_array(jsonb_build_object('idPago',v_legacy->'id_pago','idVoucher',v_legacy->'id_voucher','monto',v_total)));
  -- Solo conserva la solicitud idempotente; no vincula el pago individual a las tablas agrupadas.
  INSERT INTO public.ven_separaciones_grupo_v1(id_grupo,id_prospecto,id_proyecto,id_actor,total,solicitud,resultado)
   VALUES(p_solicitud,p_prospecto,v_proyecto,p_actor,v_total,v_req,v_resultado);
  RETURN v_resultado;
 END IF;
 INSERT INTO public.ven_separaciones_grupo_v1(id_grupo,id_prospecto,id_proyecto,id_actor,total,solicitud) VALUES(p_solicitud,p_prospecto,v_proyecto,p_actor,v_total,v_req);
 FOR v_item IN SELECT x FROM jsonb_array_elements(p_lotes) x LOOP
  v_lote:=(v_item->>'idLote')::bigint;v_politica:=public.fn_fin_politica_lote_v2(v_lote);v_monto:=(v_politica->>'montoSeparacion')::numeric;
  SELECT id_estado_lote INTO v_estado_anterior FROM public.inm_lotes WHERE id_lote=v_lote;
  v_reserva:=nextval(pg_get_serial_sequence('public.ven_reservas','id_reserva'));
  INSERT INTO public.ven_reservas(id_reserva,id_lote,id_persona,id_estado_reserva,id_moneda,codigo,fecha_reserva,fecha_vencimiento,monto_reserva,observaciones,id_usuario_registro) OVERRIDING SYSTEM VALUE
  VALUES(v_reserva,v_lote,v_persona,v_estado_reserva,v_moneda,'RES-'||v_lote||'-'||v_reserva,now(),now()+make_interval(days=>(v_politica->>'diasVencimientoSeparacion')::integer),v_monto,nullif(btrim(p_observaciones),''),p_actor);
  IF v_lote=v_principal THEN v_ancla:=v_reserva; END IF;
  INSERT INTO public.ven_separaciones_grupo_lotes_v1 VALUES(v_reserva,p_solicitud,v_monto);
  UPDATE public.inm_lotes SET id_estado_lote=v_estado_lote,fecha_actualizacion=now() WHERE id_lote=v_lote;
  INSERT INTO public.inm_lotes_historial_estado(id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario)
   VALUES(v_lote,v_estado_anterior,v_estado_lote,'Separación acumulada '||p_solicitud,now(),p_actor);
  v_reservas:=v_reservas||jsonb_build_array(jsonb_build_object('idReserva',v_reserva,'idLote',v_lote,'monto',v_monto));
 END LOOP;
 FOR v_abono IN SELECT x FROM jsonb_array_elements(p_abonos) x LOOP
  v_monto:=(v_abono->>'monto')::numeric;
  SELECT id_metodo_pago INTO STRICT v_metodo FROM public.cfg_metodos_pago WHERE codigo=v_abono->>'metodoPago' AND activo;
  v_pago:=nextval(pg_get_serial_sequence('public.pag_pagos','id_pago'));
  INSERT INTO public.pag_pagos(id_pago,id_reserva,id_estado_pago,id_metodo_pago,id_moneda,codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro) OVERRIDING SYSTEM VALUE
  VALUES(v_pago,v_ancla,v_estado_pago,v_metodo,v_moneda,'PAG-SEP-'||v_pago,v_monto,now(),nullif(btrim(v_abono->>'numeroOperacion'),''),nullif(btrim(p_observaciones),''),p_actor);
  UPDATE public.pag_pagos SET id_cuenta_declarada=(v_abono->>'idCuentaFinanciera')::bigint WHERE id_pago=v_pago;
   INSERT INTO public.pag_separaciones_grupo_abonos_v1 VALUES(v_pago,p_solicitud);
  v_voucher:=nextval(pg_get_serial_sequence('public.pag_vouchers','id_voucher'));
  INSERT INTO public.pag_vouchers(id_voucher,id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,clave_archivo,tipo_mime,tamanio_bytes,hash_sha256,fecha_carga,id_usuario_carga,activo) OVERRIDING SYSTEM VALUE
  VALUES(v_voucher,v_pago,v_estado_voucher,'VOU-SEP-'||v_voucher,1,btrim(v_abono->>'nombreArchivo'),v_abono->>'claveArchivo',v_abono->>'tipoMime',(v_abono->>'tamanioBytes')::bigint,lower(v_abono->>'hashSha256'),now(),p_actor,true);
  v_restante:=v_monto;
  FOR v_r IN SELECT l.id_reserva,l.monto-coalesce((SELECT sum(d.monto) FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_reserva=l.id_reserva),0) saldo
   FROM public.ven_separaciones_grupo_lotes_v1 l WHERE l.id_grupo=p_solicitud ORDER BY l.id_reserva LOOP
    v_asignar:=least(v_restante,v_r.saldo);
    IF v_asignar>0 THEN INSERT INTO public.pag_separaciones_grupo_distribucion_v1(id_pago,id_reserva,monto) VALUES(v_pago,v_r.id_reserva,v_asignar);v_restante:=v_restante-v_asignar; END IF;
    EXIT WHEN v_restante=0;
  END LOOP;
  IF v_restante<>0 THEN RAISE EXCEPTION 'REGISTRO_INCOMPLETO|Distribución no balanceada.'; END IF;
  v_abonos:=v_abonos||jsonb_build_array(jsonb_build_object('idPago',v_pago,'idVoucher',v_voucher,'monto',v_monto));
 END LOOP;
 IF EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 l WHERE l.id_grupo=p_solicitud AND l.monto<>coalesce((SELECT sum(d.monto) FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_reserva=l.id_reserva),0)) THEN RAISE EXCEPTION 'REGISTRO_INCOMPLETO|Distribución incompleta.'; END IF;
 v_resultado:=jsonb_build_object('success',true,'idGrupo',p_solicitud,'total',v_total,'reservas',v_reservas,'abonos',v_abonos);
 UPDATE public.ven_separaciones_grupo_v1 SET resultado=v_resultado WHERE id_grupo=p_solicitud;
 SELECT public.sp_registrar_auditoria(p_actor,'CRM'::varchar,'SEPARACION_ACUMULADA'::varchar,'SEPARACION_GRUPO'::varchar,p_solicitud::text::varchar,'EXITOSO'::varchar,'Registro de separación acumulada'::varchar,v_resultado) INTO v_evento;
 IF v_evento IS NULL THEN RAISE EXCEPTION 'AUDITORIA_FALLIDA|No se registró auditoría.'; END IF;
 RETURN v_resultado;
END; $function$;

CREATE OR REPLACE FUNCTION public.sp_crm_registrar_venta_pendiente_v14(p_actor bigint, p_prospecto bigint, p_lote bigint, p_modalidad character varying, p_monto_total numeric, p_monto_inicial numeric, p_numero_cuotas integer, p_tasa_mensual_pct numeric, p_observaciones text, p_datos jsonb, p_pago jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_id_politica_esperada bigint;
 v_persona bigint; v_origen integer; v_doc_tipo integer; v_asignado bigint; v_nuevo_asesor bigint;
 v_nombre text; v_paterno text; v_materno text; v_email text; v_telefono text;
 v_doc text; v_tipo text; v_direccion text; v_motivo text; v_mensaje text;
 v_proyecto bigint; v_contacto_id bigint; v_doc_id bigint; v_dir_id bigint;
 v_valor text; v_verificado boolean; v_actual_tipo integer;
 v_cantidad_documentos integer;
 v_resultado jsonb; v_tipo_contacto integer;
 v_metodo text; v_id_metodo integer; v_requiere_numero boolean;
 v_numero_operacion text; v_archivos jsonb; v_archivo jsonb;
 v_key text; v_nombre_archivo text; v_mime text; v_size bigint;
 v_archivos_vistos text[]:='{}'::text[];
 v_cantidad integer; v_id_venta bigint; v_monto_objetivo numeric;
 v_estado_civil text; v_conyuge jsonb;
 v_conyuge_nombres text; v_conyuge_paterno text;
 v_conyuge_materno text; v_conyuge_telefono text;
 v_conyuge_correo text; v_conyuge_tipo text;
 v_conyuge_documento text;
 v_referencia text; v_pais text; v_departamento text;
 v_provincia text; v_distrito text;
 v_id_pais bigint; v_id_departamento bigint; v_id_provincia bigint; v_id_distrito bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
    OR NOT coalesce(public.fn_crm_puede_consultar_prospecto(p_actor,p_prospecto),false)
 THEN RAISE EXCEPTION 'DENEGADO|No puede registrar esta venta.'; END IF;
 IF p_pago IS NULL OR jsonb_typeof(p_pago)<>'object' THEN
   RAISE EXCEPTION 'PAGO_INVALIDO|Seleccione método de pago y adjunte los comprobantes necesarios.';
 END IF;
 v_metodo:=upper(trim(coalesce(p_pago->>'metodoPago','')));
 SELECT id_metodo_pago,requiere_numero_operacion
  INTO v_id_metodo,v_requiere_numero
 FROM public.cfg_metodos_pago WHERE codigo=v_metodo AND activo;
 IF v_id_metodo IS NULL THEN
   RAISE EXCEPTION 'METODO_PAGO_INVALIDO|Seleccione un método de pago activo.';
 END IF;
 v_numero_operacion:=trim(coalesce(p_pago->>'numeroOperacion',''));
 IF length(v_numero_operacion)>80 OR
    (v_requiere_numero AND v_numero_operacion='')
 THEN RAISE EXCEPTION 'OPERACION_REQUERIDA|Indique el número de operación del pago.';
 END IF;
 v_archivos:=p_pago->'comprobantes';
 IF v_archivos IS NULL OR jsonb_typeof(v_archivos)<>'array'
 THEN RAISE EXCEPTION 'ARCHIVOS_INVALIDOS|Se esperaba lista de comprobantes.';
 END IF;
 v_cantidad:=jsonb_array_length(v_archivos);
 IF v_cantidad>8 OR (v_metodo<>'EFECTIVO' AND v_cantidad=0)
 THEN RAISE EXCEPTION 'VOUCHER_REQUERIDO|Adjunte de 1 a 8 comprobantes, excepto si paga en efectivo.';
 END IF;
 FOR v_archivo IN SELECT value FROM jsonb_array_elements(v_archivos) LOOP
   v_key:=coalesce(v_archivo->>'claveArchivo','');
   v_nombre_archivo:=coalesce(v_archivo->>'nombreArchivo','');
   v_mime:=coalesce(v_archivo->>'tipoMime','');
   IF coalesce(v_archivo->>'tamanioBytes','') !~ '^[0-9]+$' THEN
     RAISE EXCEPTION 'ARCHIVO_INVALIDO|Tamaño de comprobante inválido.';
   END IF;
   v_size:=(v_archivo->>'tamanioBytes')::bigint;
   IF v_key !~ ('^ventas/p-'||p_prospecto::text||'/l-'||
       p_lote::text||'/[a-f0-9-]{36}\.(pdf|jpg|png|webp)$')
      OR v_nombre_archivo='' OR length(v_nombre_archivo)>255
      OR v_mime NOT IN('application/pdf','image/jpeg','image/png','image/webp')
      OR v_size<1 OR v_size>5242880 OR v_key=ANY(v_archivos_vistos)
      OR EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE clave_archivo=v_key)
   THEN RAISE EXCEPTION 'ARCHIVO_INVALIDO|Referencia de comprobante inválida o duplicada.';
   END IF;
   IF NOT EXISTS (
      SELECT 1 FROM storage.objects obj WHERE obj.bucket_id='vouchers-ventas-private'
       AND obj.name=v_key AND obj.metadata->>'mimetype'=v_mime
       AND (obj.metadata->>'size') ~ '^[0-9]+$'
       AND (obj.metadata->>'size')::bigint=v_size
   ) THEN RAISE EXCEPTION 'VOUCHER_NO_CARGADO|Archivo no encontrado o distinto del enviado.';
   END IF;
   v_archivos_vistos:=array_append(v_archivos_vistos,v_key);
 END LOOP;

 IF p_datos IS NULL OR jsonb_typeof(p_datos)<>'object'
    OR (p_datos->>'idProspecto') IS DISTINCT FROM p_prospecto::text
 THEN RAISE EXCEPTION 'DATOS_COMPRADOR_REQUERIDOS|Revise los datos del cliente antes de registrar.'; END IF;
 IF p_datos->'identidadVerificada' IS DISTINCT FROM 'true'::jsonb THEN
  RAISE EXCEPTION 'IDENTIDAD_NO_VERIFICADA|Debe confirmar el cotejo del documento del comprador.';
 END IF;
 PERFORM 1 FROM public.inm_lotes WHERE id_lote=p_lote FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'LOTE_NO_DISPONIBLE|Lote inexistente.'; END IF;
 -- Esta confirmación queda vinculada exactamente a la política aceptada.
 PERFORM 1 FROM public.cfg_fin_politica_activa WHERE id=1 FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|No hay política activa.'; END IF;
 IF coalesce(p_pago->>'idPoliticaEsperada','') !~ '^[1-9][0-9]{0,17}$' THEN
   RAISE EXCEPTION 'POLITICA_REQUERIDA|Actualice el formulario y confirme nuevamente las condiciones.';
 END IF;
 v_id_politica_esperada:=(p_pago->>'idPoliticaEsperada')::bigint;
 IF v_id_politica_esperada IS DISTINCT FROM
      (public.fn_fin_politica_para_venta_v1(p_prospecto,p_lote)->>'idPolitica')::bigint THEN
   RAISE EXCEPTION 'POLITICA_CAMBIO|La política cambió: revise cuotas e intereses antes de confirmar.';
 END IF;
 SELECT id_persona INTO STRICT v_persona FROM public.crm_prospectos
 WHERE id_prospecto=p_prospecto AND activo FOR UPDATE;
 PERFORM 1 FROM public.core_personas
 WHERE id_persona=v_persona AND activo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'PERSONA_INVALIDA|La persona no esta activa.'; END IF;

 v_nombre:=btrim(coalesce(p_datos->>'nombres',''));
 v_paterno:=btrim(coalesce(p_datos->>'apellidoPaterno',''));
 v_materno:=btrim(coalesce(p_datos->>'apellidoMaterno',''));
 v_email:=lower(btrim(coalesce(p_datos->>'correo','')));
 v_telefono:=btrim(coalesce(p_datos->>'telefono',''));
 v_tipo:=upper(btrim(coalesce(p_datos->>'tipoDocumento','')));
 v_doc:=upper(btrim(coalesce(p_datos->>'numeroDocumento','')));
 v_direccion:=btrim(coalesce(p_datos->>'direccion',''));
 v_referencia:=btrim(coalesce(p_datos->>'referencia',''));
 v_motivo:=btrim(coalesce(p_datos->>'motivoContacto',''));
 v_mensaje:=btrim(coalesce(p_datos->>'mensaje',''));
 IF v_nombre !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
    OR length(v_nombre)<2 OR length(v_nombre)>120
    OR v_paterno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
    OR length(v_paterno)<2 OR length(v_paterno)>80
    OR (v_materno<>'' AND
       (v_materno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_materno)>80))
    OR length(concat_ws(' ',v_nombre,v_paterno,nullif(v_materno,'')))>150
    OR v_email !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$'
    OR length(v_email)>180 OR v_telefono !~ '^([0-9]{7,15}|\+[1-9][0-9]{6,14})$'
    OR length(v_direccion)=0 OR length(v_direccion)>255
    OR length(v_referencia)>255 OR length(v_motivo)>150
    OR length(v_mensaje)>4000
 THEN RAISE EXCEPTION 'DATOS_COMPRADOR_INVALIDOS|Revise los datos personales, contacto y dirección del comprador.'; END IF;
 IF NOT (CASE v_tipo
   WHEN 'DNI' THEN v_doc ~ '^[0-9]{8}$'
   WHEN 'RUC' THEN v_doc ~ '^[0-9]{11}$'
   WHEN 'CE' THEN v_doc ~ '^[0-9]{9,12}$'
   WHEN 'PASAPORTE' THEN v_doc ~ '^[A-Z0-9]{6,20}$'
   ELSE false END)
 THEN RAISE EXCEPTION 'DOCUMENTO_INVALIDO|El documento no cumple el formato indicado.'; END IF;
 SELECT id_tipo_documento INTO v_doc_tipo FROM public.cfg_tipos_documento
 WHERE codigo=v_tipo AND activo;
 SELECT id_origen_prospecto INTO v_origen FROM public.cfg_origenes_prospecto
 WHERE codigo=p_datos->>'origenCodigo' AND activo;
 IF v_doc_tipo IS NULL OR v_origen IS NULL
 THEN RAISE EXCEPTION 'CATALOGO_INVALIDO|Documento u origen no valido.'; END IF;
 IF coalesce(p_datos->>'idProyectoInteres','') !~ '^[0-9]+$'
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|Seleccione un proyecto.'; END IF;
 v_proyecto:=(p_datos->>'idProyectoInteres')::bigint;
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=v_proyecto AND activo)
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|Proyecto inactivo o inexistente.'; END IF;
 -- Evita registrar la adquisición bajo un interés de proyecto distinto al lote real.
 IF v_proyecto IS DISTINCT FROM (SELECT l.id_proyecto FROM public.inm_lotes l WHERE l.id_lote=p_lote AND l.activo)
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|La ficha contractual no coincide con el proyecto del lote.'; END IF;

 -- Un cambio en documentos/contactos verificados requiere su flujo formal de evidencias.
 SELECT d.id_persona_documento,d.id_tipo_documento,d.numero_documento,d.verificado
 INTO v_doc_id,v_actual_tipo,v_valor,v_verificado
 FROM public.core_personas_documentos d
 WHERE d.id_persona=v_persona AND d.activo
 ORDER BY d.principal DESC,d.id_persona_documento DESC LIMIT 1 FOR UPDATE;
 IF v_doc_id IS NOT NULL AND
     (v_actual_tipo<>v_doc_tipo OR upper(btrim(v_valor))<>v_doc) THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'DOCUMENTO_VERIFICADO|El cambio requiere revision documental con evidencias.';
   END IF;
   UPDATE public.core_personas_documentos SET
     id_tipo_documento=v_doc_tipo,numero_documento=v_doc,verificado=false,
     fecha_actualizacion=now()
   WHERE id_persona_documento=v_doc_id;
 ELSIF v_doc_id IS NULL THEN
   INSERT INTO public.core_personas_documentos(
     id_persona,id_tipo_documento,numero_documento,principal,verificado
   ) VALUES(v_persona,v_doc_tipo,v_doc,true,false);
 END IF;

 -- El cotejo expreso de identidad se guarda atomicamente con la venta pendiente.
 SELECT count(*) INTO v_cantidad_documentos FROM public.core_personas_documentos d
 WHERE d.id_persona=v_persona AND d.principal IS TRUE AND d.activo IS TRUE
  AND d.id_tipo_documento=v_doc_tipo AND upper(btrim(d.numero_documento))=v_doc;
 IF v_cantidad_documentos <> 1 OR EXISTS (
  SELECT 1 FROM public.core_personas_documentos d
  WHERE d.id_persona<>v_persona AND d.id_tipo_documento=v_doc_tipo
   AND upper(btrim(d.numero_documento))=v_doc
 ) THEN
  RAISE EXCEPTION 'IDENTIDAD_NO_APTA|Documento principal ambiguo, duplicado o inconsistente.';
 END IF;
 UPDATE public.core_personas_documentos SET verificado=TRUE,fecha_actualizacion=now()
 WHERE id_persona=v_persona AND principal IS TRUE AND activo IS TRUE
  AND id_tipo_documento=v_doc_tipo AND upper(btrim(numero_documento))=v_doc;

 SELECT id_tipo_contacto INTO STRICT v_tipo_contacto FROM public.cfg_tipos_contacto
 WHERE codigo='EMAIL' AND activo;
 SELECT id_persona_contacto,valor,verificado INTO v_contacto_id,v_valor,v_verificado
 FROM public.core_personas_contactos
 WHERE id_persona=v_persona AND id_tipo_contacto=v_tipo_contacto AND activo
 ORDER BY principal DESC,id_persona_contacto DESC LIMIT 1 FOR UPDATE;
 IF v_contacto_id IS NOT NULL AND lower(btrim(v_valor))<>v_email THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'CORREO_VERIFICADO|El cambio de correo requiere confirmacion de identidad.';
   END IF;
   UPDATE public.core_personas_contactos SET valor=v_email,verificado=false,
      fecha_actualizacion=now() WHERE id_persona_contacto=v_contacto_id;
 ELSIF v_contacto_id IS NULL THEN
   INSERT INTO public.core_personas_contactos(
     id_persona,id_tipo_contacto,valor,principal,verificado,permite_notificaciones)
   VALUES(v_persona,v_tipo_contacto,v_email,true,false,false);
 END IF;

 SELECT id_tipo_contacto INTO STRICT v_tipo_contacto FROM public.cfg_tipos_contacto
 WHERE codigo='CELULAR' AND activo;
 v_contacto_id:=NULL;v_valor:=NULL;v_verificado:=NULL;
 SELECT id_persona_contacto,valor,verificado INTO v_contacto_id,v_valor,v_verificado
 FROM public.core_personas_contactos
 WHERE id_persona=v_persona AND id_tipo_contacto=v_tipo_contacto AND activo
 ORDER BY principal DESC,id_persona_contacto DESC LIMIT 1 FOR UPDATE;
 IF v_contacto_id IS NOT NULL AND regexp_replace(v_valor,'[ ()-]','','g')<>v_telefono THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'TELEFONO_VERIFICADO|El cambio de telefono requiere verificacion.';
   END IF;
   UPDATE public.core_personas_contactos SET valor=v_telefono,verificado=false,
      fecha_actualizacion=now() WHERE id_persona_contacto=v_contacto_id;
 ELSIF v_contacto_id IS NULL THEN
   INSERT INTO public.core_personas_contactos(
     id_persona,id_tipo_contacto,valor,principal,verificado,permite_notificaciones)
   VALUES(v_persona,v_tipo_contacto,v_telefono,true,false,false);
 END IF;

 -- Resolver jerarquía real desde el catálogo de ubicaciones:
 IF coalesce(p_datos->>'idPais','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idDepartamento','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idProvincia','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idDistrito','') !~ '^[0-9]+$'
 THEN
   RAISE EXCEPTION 'UBICACION_INVALIDA|Seleccione país, departamento, provincia y distrito.';
 END IF;
 v_id_pais:=(p_datos->>'idPais')::bigint;
 v_id_departamento:=(p_datos->>'idDepartamento')::bigint;
 v_id_provincia:=(p_datos->>'idProvincia')::bigint;
 v_id_distrito:=(p_datos->>'idDistrito')::bigint;

 SELECT pais.nombre,dep.nombre,prov.nombre,dist.nombre
 INTO v_pais,v_departamento,v_provincia,v_distrito
 FROM public.cfg_ubicaciones_geograficas pais
 JOIN public.cfg_ubicaciones_geograficas dep
   ON dep.id_ubicacion_padre=pais.id_ubicacion
 JOIN public.cfg_ubicaciones_geograficas prov
   ON prov.id_ubicacion_padre=dep.id_ubicacion
 JOIN public.cfg_ubicaciones_geograficas dist
   ON dist.id_ubicacion_padre=prov.id_ubicacion
 WHERE pais.id_ubicacion=v_id_pais AND pais.tipo='PAIS'
   AND pais.pais_iso2='PE'
   AND dep.id_ubicacion=v_id_departamento AND dep.tipo='DEPARTAMENTO'
   AND prov.id_ubicacion=v_id_provincia AND prov.tipo='PROVINCIA'
   AND dist.id_ubicacion=v_id_distrito AND dist.tipo='DISTRITO'
   AND pais.activo AND dep.activo AND prov.activo AND dist.activo
   AND pais.estado_verificacion='VALIDADO'
   AND dep.estado_verificacion='VALIDADO'
   AND prov.estado_verificacion='VALIDADO'
   AND dist.estado_verificacion='VALIDADO';
 IF NOT FOUND THEN
   RAISE EXCEPTION 'UBICACION_INVALIDA|La ubicación no corresponde a la jerarquía seleccionada.';
 END IF;

 -- Estado civil solicitado para la preparación contractual.
 v_estado_civil:=upper(trim(coalesce(p_datos->>'estadoCivil','')));
 IF v_estado_civil NOT IN ('SOLTERO','CASADO','DIVORCIADO','VIUDO') THEN
    RAISE EXCEPTION 'ESTADO_CIVIL_INVALIDO|Seleccione un estado civil válido.';
 END IF;
 IF v_estado_civil='CASADO' THEN
    v_conyuge:=p_datos->'conyuge';
    IF v_conyuge IS NULL OR jsonb_typeof(v_conyuge)<>'object' THEN
      RAISE EXCEPTION 'CONYUGE_REQUERIDO|Complete la información del cónyuge.';
    END IF;
    v_conyuge_nombres:=trim(coalesce(v_conyuge->>'nombres',''));
    v_conyuge_paterno:=trim(coalesce(v_conyuge->>'apellidoPaterno',''));
    v_conyuge_materno:=trim(coalesce(v_conyuge->>'apellidoMaterno',''));
    v_conyuge_telefono:=trim(coalesce(v_conyuge->>'telefono',''));
    v_conyuge_correo:=lower(trim(coalesce(v_conyuge->>'correo','')));
    v_conyuge_tipo:=upper(trim(coalesce(v_conyuge->>'tipoDocumento','')));
    v_conyuge_documento:=upper(trim(coalesce(v_conyuge->>'numeroDocumento','')));
    IF v_conyuge_nombres !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_conyuge_nombres)<2 OR length(v_conyuge_nombres)>120
       OR v_conyuge_paterno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_conyuge_paterno)<2 OR length(v_conyuge_paterno)>80
       OR (v_conyuge_materno<>'' AND (length(v_conyuge_materno)>80 OR
          v_conyuge_materno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'))
       OR v_conyuge_telefono !~ '^([0-9]{7,15}|\+[1-9][0-9]{6,14})$'
       OR v_conyuge_correo !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$'
       OR length(v_conyuge_correo)>180
       OR NOT (CASE v_conyuge_tipo
         WHEN 'DNI' THEN v_conyuge_documento ~ '^[0-9]{8}$'
         WHEN 'RUC' THEN v_conyuge_documento ~ '^[0-9]{11}$'
         WHEN 'CE' THEN v_conyuge_documento ~ '^[0-9]{9,12}$'
         WHEN 'PASAPORTE' THEN v_conyuge_documento ~ '^[A-Z0-9]{6,20}$'
         ELSE false END)
       OR (v_conyuge_tipo=v_tipo AND v_conyuge_documento=v_doc)
    THEN
      RAISE EXCEPTION 'CONYUGE_INVALIDO|Revise nombres, contacto y documento del cónyuge.';
    END IF;
 END IF;

 UPDATE public.core_personas SET estado_civil_codigo=v_estado_civil
  WHERE id_persona=v_persona;
 IF v_estado_civil='CASADO' THEN
   INSERT INTO public.core_personas_conyuges(
    id_persona,nombres,apellido_paterno,apellido_materno,
    telefono,correo,tipo_documento,numero_documento,activo,fecha_actualizacion)
   VALUES(v_persona,v_conyuge_nombres,v_conyuge_paterno,nullif(v_conyuge_materno,''),
     v_conyuge_telefono,v_conyuge_correo,v_conyuge_tipo,v_conyuge_documento,true,now())
   ON CONFLICT(id_persona) DO UPDATE SET
     nombres=excluded.nombres,apellido_paterno=excluded.apellido_paterno,
     apellido_materno=excluded.apellido_materno,telefono=excluded.telefono,
     correo=excluded.correo,tipo_documento=excluded.tipo_documento,
     numero_documento=excluded.numero_documento,activo=true,fecha_actualizacion=now();
 ELSE
   UPDATE public.core_personas_conyuges SET activo=false,fecha_actualizacion=now()
   WHERE id_persona=v_persona;
 END IF;

 UPDATE public.core_personas SET nombres=v_nombre,apellido_paterno=v_paterno,
   apellido_materno=nullif(v_materno,''),fecha_actualizacion=now()
 WHERE id_persona=v_persona;

 SELECT id_persona_direccion INTO v_dir_id
 FROM public.core_personas_direcciones WHERE id_persona=v_persona AND activo
 ORDER BY principal DESC,id_persona_direccion DESC LIMIT 1 FOR UPDATE;
 IF v_dir_id IS NOT NULL THEN
   UPDATE public.core_personas_direcciones
   SET direccion=v_direccion,referencia=nullif(v_referencia,''),
       pais=v_pais,departamento=v_departamento,
       provincia=v_provincia,distrito=v_distrito,
       fecha_actualizacion=now()
   WHERE id_persona_direccion=v_dir_id;
 ELSE
   INSERT INTO public.core_personas_direcciones(
     id_persona,tipo,direccion,referencia,pais,departamento,
     provincia,distrito,principal
   ) VALUES(
     v_persona,'DOMICILIO',v_direccion,nullif(v_referencia,''),
     v_pais,v_departamento,v_provincia,v_distrito,true);
 END IF;
 -- En recompra preservar el canal de captación histórico del prospecto original.
 UPDATE public.crm_prospectos SET id_origen_prospecto=v_origen,
   fecha_actualizacion=now()
 WHERE id_prospecto=p_prospecto AND NOT EXISTS (
   SELECT 1 FROM public.cfg_estados_prospecto e
   WHERE e.id_estado_prospecto=crm_prospectos.id_estado_prospecto
     AND e.codigo='CONVERTIDO'
 );
 UPDATE public.crm_prospectos_intereses
   SET fecha_interes=now(),fecha_actualizacion=now()
 WHERE id_prospecto=p_prospecto AND id_proyecto=v_proyecto AND activo;
 IF NOT FOUND THEN
   INSERT INTO public.crm_prospectos_intereses(id_prospecto,id_proyecto,activo)
   VALUES(p_prospecto,v_proyecto,true);
 END IF;

 SELECT id_asesor INTO v_asignado FROM public.com_asignaciones_prospecto
 WHERE id_prospecto_vigente=p_prospecto AND fecha_fin IS NULL LIMIT 1;
 IF p_datos ? 'idAsesor' AND p_datos->>'idAsesor' IS NOT NULL THEN
   IF (p_datos->>'idAsesor') !~ '^[0-9]+$'
   THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Seleccione un asesor valido.'; END IF;
   v_nuevo_asesor:=(p_datos->>'idAsesor')::bigint;
   IF v_nuevo_asesor IS DISTINCT FROM v_asignado THEN
     IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.edit'::varchar),false)
       OR NOT EXISTS(
         SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r ON r.id_rol=ur.id_rol
         WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
           AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'sales.reassign_advisor'::varchar),false)
       ) THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia o Supervisor comercial pueden reasignar asesor.'; END IF;
     PERFORM public.sp_crm_asignar_asesor_v3(
       p_actor,p_prospecto,v_nuevo_asesor,'Reasignacion durante validacion contractual');
   END IF;
 END IF;

 -- Crear una venta y vincular su cliente en el mismo contexto transaccional.
 v_resultado:=public.sp_crm_registrar_venta_pendiente_v10(
   p_actor,p_prospecto,p_lote,p_modalidad,p_monto_total,
   p_monto_inicial,p_numero_cuotas,p_tasa_mensual_pct,p_observaciones);
 -- El registro sigue siendo pendiente de auditoría; no constituye pago aprobado.
 v_id_venta:=(v_resultado->>'idVenta')::bigint;
 v_monto_objetivo:=CASE WHEN p_modalidad='FINANCIADA'
   THEN (v_resultado->>'montoInicialAdicional')::numeric
   ELSE (v_resultado->>'saldoContado')::numeric END;
 IF v_monto_objetivo IS NULL THEN
   v_monto_objetivo:=p_monto_total-coalesce((v_resultado->>'montoReservaAplicable')::numeric,0);
 END IF;
 IF (v_monto_objetivo>0 AND v_cantidad NOT BETWEEN 1 AND 8) OR (v_monto_objetivo=0 AND v_cantidad<>0) THEN
   RAISE EXCEPTION 'VOUCHER_REQUERIDO|Adjunte comprobantes para cubrir el importe exigido; si no hay pago, no adjunte comprobante.';
 END IF;
 IF v_monto_objetivo>0 THEN PERFORM sgi_finanzas_privado.fn_fin_validar_cuenta_declarada_v3((p_pago->>'idCuentaFinanciera')::bigint,(SELECT id_moneda FROM public.ven_ventas WHERE id_venta=v_id_venta),v_id_metodo); END IF;
 INSERT INTO public.ven_ventas_medios_pago(
   id_venta,id_metodo_pago,numero_operacion,monto_pendiente_revision,
   tipo_abono,id_usuario_registro
 ) VALUES (v_id_venta,v_id_metodo,nullif(v_numero_operacion,''),
   v_monto_objetivo,CASE WHEN p_modalidad='FINANCIADA' THEN 'INICIAL' ELSE 'CONTADO' END,p_actor);
 FOR v_archivo IN SELECT value FROM jsonb_array_elements(v_archivos) LOOP
   INSERT INTO public.ven_ventas_comprobantes(
     id_venta,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes)
   VALUES (v_id_venta,v_archivo->>'claveArchivo',
     v_archivo->>'nombreArchivo',v_archivo->>'tipoMime',
     (v_archivo->>'tamanioBytes')::bigint);
 END LOOP;
 IF v_monto_objetivo>0 THEN UPDATE public.ven_ventas_medios_pago SET id_cuenta_declarada=(p_pago->>'idCuentaFinanciera')::bigint WHERE id_venta=v_id_venta; END IF;
 INSERT INTO public.crm_ventas_datos_comprador(
   id_venta,id_prospecto,id_persona,id_usuario_revision,datos_revisados
 ) VALUES(
   (v_resultado->>'idVenta')::bigint,p_prospecto,v_persona,p_actor,
   p_datos||jsonb_build_object('revisadoEn',now(),'modalidad',p_modalidad,
     'idLote',p_lote,'precioVenta',p_monto_total)
 );
 PERFORM public.sp_registrar_auditoria(
  p_actor,'CRM','VERIFICAR_IDENTIDAD_COMPRADOR','core_personas_documentos',
  v_persona::varchar,'EXITOSO',
  'Cotejo de identidad efectuado al registrar la venta pendiente.',
  jsonb_build_object('idPersona',v_persona,'idProspecto',p_prospecto,
   'idVenta',v_id_venta,'tipoDocumento',v_tipo)
 );
 RETURN v_resultado||jsonb_build_object('datosCompradorRevisados',true,'identidadVerificada',true,'habilitadoFinanzas',sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_id_venta),'mensaje','Solicitud registrada. El contrato requiere validación financiera previa.');
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_separacion_v1(p_actor bigint, p_voucher bigint, p_cuenta bigint, p_observaciones text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r record;c record;decision jsonb;mov jsonb;cat bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view y finance.edit.'; END IF;
 IF p_voucher IS NULL OR p_voucher<=0 OR p_cuenta IS NULL OR p_cuenta<=0 OR length(coalesce(p_observaciones,''))>500
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta y comprobante obligatorios.'; END IF;
 -- El procedimiento anterior bloquea lote/reserva/pago/voucher en el orden establecido,
 -- mantiene las reglas de reservas múltiples y nunca reactiva una reserva vencida.
 decision:=public.sp_finanzas_revisar_voucher_separacion_v1(p_actor,p_voucher,true,NULL,p_observaciones);
 SELECT p.id_pago,p.id_moneda,p.id_usuario_registro,v.id_usuario_carga,v.activo,
 v.clave_archivo,v.tipo_mime,v.tamanio_bytes,mp.codigo metodo INTO STRICT r
 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago)
 JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE v.id_voucher=p_voucher AND p.id_reserva IS NOT NULL FOR UPDATE OF p,v;
 IF NOT r.activo OR p_actor IN(r.id_usuario_registro,r.id_usuario_carga)
 THEN RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|Revisor debe ser diferente del registrador.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-separacion-private'
  AND o.name=r.clave_archivo AND o.archived_at IS NULL AND o.is_delete_marker=false
  AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
  AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes AND r.tamanio_bytes BETWEEN 1 AND 5242880)
 THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Comprobante privado no verificable.'; END IF;
 SELECT cf.id_moneda,cf.activo,cf.permite_ingresos,cf.fecha_cierre,cf.codigo,t.codigo tipo INTO c
 FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
 IF NOT FOUND OR c.activo IS DISTINCT FROM true OR c.permite_ingresos IS DISTINCT FROM true OR c.fecha_cierre IS NOT NULL
 OR c.codigo ILIKE 'DEMO-%' OR c.id_moneda IS DISTINCT FROM r.id_moneda
 OR NOT ((r.metodo IN ('TRANSFERENCIA','DEPOSITO') AND c.tipo='BANCO') OR (r.metodo='EFECTIVO' AND c.tipo='CAJA') OR (r.metodo='YAPE_PLIN' AND c.tipo='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Selecciona una cuenta real compatible.'; END IF;
 SELECT id_categoria INTO STRICT cat FROM public.fin_categorias WHERE codigo='INGRESO_SEPARACION_LOTE' AND activo;
 IF EXISTS(SELECT 1 FROM public.pag_pagos p WHERE p.id_pago=r.id_pago AND p.id_cuenta_declarada IS NOT NULL AND p.id_cuenta_declarada<>p_cuenta) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta verificada debe coincidir con la declarada.'; END IF;
 mov:=public.sp_finanzas_conciliar_pago_confirmado_v1(p_actor,r.id_pago,p_cuenta,cat);
 IF (mov->>'success')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'CONCILIACION_INCOMPLETA|No se registró el ingreso.'; END IF;
 RETURN decision||jsonb_build_object('success',true,'idMovimiento',mov->'idMovimiento','conciliado',true,'message','Cobro de separación confirmado y conciliado. Se conserva la vigencia comercial correspondiente.');
END $function$;

CREATE OR REPLACE FUNCTION public.sp_fin_conciliar_cobro_venta_v1(p_actor bigint, p_venta bigint, p_cuenta bigint, p_fecha_operacion date, p_referencia character varying DEFAULT NULL::character varying, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_m RECORD; v_comp RECORD; v_rev RECORD; v_cta RECORD;
 v_plan RECORD; v_plan_id BIGINT; v_tipo VARCHAR; v_codigo_categoria VARCHAR; v_metodo VARCHAR;
 v_est_pago INT;v_est_voucher INT;v_est_mov INT;v_categoria BIGINT;
 v_pago BIGINT;v_voucher BIGINT;v_mov BIGINT;v_credito NUMERIC:=0;
 v_ref TEXT:=nullif(btrim(p_referencia),'');
 v_codigo VARCHAR; v_aplicacion JSONB;
 v_inicial_previa numeric:=0; v_inicial_unificada boolean:=false;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(
   public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos de edición de Finanzas.'; END IF;
 IF p_venta IS NULL OR p_venta<=0 OR p_cuenta IS NULL OR p_cuenta<=0
   OR p_fecha_operacion IS NULL OR p_fecha_operacion>(now() AT TIME ZONE 'America/Lima')::date
   OR p_fecha_operacion<DATE '2000-01-01'
   OR length(COALESCE(p_referencia,''))>100
   OR length(COALESCE(p_observaciones,''))>300
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta, fecha o referencia inválida.'; END IF;

 SELECT m.id_venta,m.id_usuario_registro,m.estado_revision,m.id_metodo_pago,
   m.monto_pendiente_revision,m.tipo_abono,m.numero_operacion,
   v.id_reserva,v.id_moneda,v.precio_venta,v.fecha_venta,
   ev.codigo AS estado_venta,mv.codigo AS modalidad
 INTO v_m
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 WHERE m.id_venta=p_venta FOR UPDATE OF m;
 IF EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago m WHERE m.id_venta=p_venta AND m.id_cuenta_declarada IS NOT NULL AND m.id_cuenta_declarada<>p_cuenta) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta verificada debe coincidir con la declarada.'; END IF;
 IF NOT FOUND OR v_m.estado_revision<>'APROBADO'
   OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta) OR v_m.monto_pendiente_revision<=0
   OR p_actor=v_m.id_usuario_registro THEN
   RAISE EXCEPTION 'COBRO_NO_APTO|Requiere evidencia aprobada y segregación de funciones.';
 END IF;

 SELECT * INTO v_rev
 FROM public.fin_revisiones_comprobantes_venta_v1 r
 WHERE r.id_venta=p_venta AND r.decision='APROBADO'
 FOR UPDATE;
 IF NOT FOUND OR v_rev.id_pago IS NOT NULL
 THEN RAISE EXCEPTION 'CONCILIACION_DUPLICADA|Revisión inexistente o ya contabilizada.'; END IF;

 SELECT c.* INTO v_comp FROM public.ven_ventas_comprobantes c
 WHERE c.id_venta=p_venta AND c.id_comprobante=v_rev.id_comprobante
 FOR UPDATE;
 IF NOT FOUND OR v_comp.estado_revision<>'APROBADO'
   OR (SELECT COUNT(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta)<>1
   OR NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v_comp.clave_archivo
        AND o.archived_at IS NULL AND o.is_delete_marker=FALSE
        AND lower(COALESCE(o.metadata->>'mimetype',''))=v_comp.tipo_mime
        AND COALESCE((o.metadata->>'size')::BIGINT,0)=v_comp.tamanio_bytes
   )
 THEN RAISE EXCEPTION 'COMPROBANTE_NO_APTO|Evidencia aprobada no verificable o múltiple.'; END IF;

 SELECT c.id_cuenta_financiera,c.codigo AS codigo_cuenta,c.id_moneda,
   c.permite_ingresos,c.activo,c.fecha_cierre,t.codigo AS tipo
 INTO v_cta
 FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera t ON t.id_tipo_cuenta_financiera=c.id_tipo_cuenta_financiera
 WHERE c.id_cuenta_financiera=p_cuenta
 FOR UPDATE OF c;
 IF NOT FOUND OR NOT v_cta.activo OR NOT v_cta.permite_ingresos
   OR v_cta.fecha_cierre IS NOT NULL OR v_cta.id_moneda<>v_m.id_moneda
   OR v_cta.codigo_cuenta ILIKE 'DEMO-%'
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Configure una cuenta receptora real y de la misma moneda.'; END IF;

 SELECT codigo INTO v_metodo FROM public.cfg_metodos_pago WHERE id_metodo_pago=v_m.id_metodo_pago AND activo;
 IF v_metodo IS NULL
   OR (v_metodo IN ('TRANSFERENCIA','DEPOSITO') AND v_cta.tipo<>'BANCO')
   OR (v_metodo='EFECTIVO' AND v_cta.tipo<>'CAJA')
   OR (v_metodo='YAPE_PLIN' AND v_cta.tipo<>'BILLETERA_DIGITAL')
   OR v_metodo='OTRO'
 THEN RAISE EXCEPTION 'METODO_INCOMPATIBLE|El tipo de cuenta no corresponde al medio de cobro.'; END IF;
 IF v_metodo<>'EFECTIVO' AND length(COALESCE(v_ref,''))<4
 THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|Introduzca referencia bancaria verificada.'; END IF;
 -- Serializa referencias iguales entre operaciones diferentes: hasta tener cobros agrupados,
 -- no atribuir una misma transferencia a ventas múltiples.
 IF v_ref IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(
      'FIN_VENTA:'||v_m.id_moneda::text||':'||lower(v_ref),0));
   IF EXISTS (
     SELECT 1 FROM public.pag_pagos p
     JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
     WHERE p.id_moneda=v_m.id_moneda AND lower(btrim(COALESCE(p.numero_operacion,'')))=lower(v_ref)
       AND e.codigo='CONFIRMADO'
   ) THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|Transferencia ya registrada en otra operación.'; END IF;
 END IF;

 -- Los pagos de separación acreditados son independientes de los nuevos cobros.
 IF v_m.modalidad='CONTADO' AND v_m.tipo_abono='CONTADO' THEN
   IF v_m.id_reserva IS NOT NULL THEN
     v_credito:=CASE WHEN v_m.estado_venta='PENDIENTE' THEN sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta,v_m.id_reserva) ELSE public.fn_sep_credito_venta_confirmado_v1(p_venta,v_m.id_reserva) END;
     IF v_credito IS NULL THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero el crédito de separación en una cuenta real.'; END IF;
   END IF;
   IF v_m.monto_pendiente_revision<>ROUND(v_m.precio_venta-v_credito,2)
   THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|Contado y separación no cuadran.'; END IF;
 ELSIF v_m.modalidad='FINANCIADA' AND v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' AND sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta,v_m.id_reserva) IS NULL
   THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero la separación.'; END IF;
   SELECT pp.id_plan_pago,pp.monto_inicial,pp.id_moneda,pp.es_vigente
   INTO v_plan FROM public.pag_planes_pago pp
   WHERE pp.id_venta=p_venta AND pp.es_vigente FOR UPDATE;
   IF NOT FOUND THEN
      RAISE EXCEPTION 'INICIAL_INCONSISTENTE|Plan de financiamiento no encontrado.';
   END IF;
   v_plan_id:=v_plan.id_plan_pago;
   v_inicial_unificada:=v_m.estado_venta='CONTRATADA' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 x WHERE x.id_venta=p_venta);
   IF v_inicial_unificada THEN
     SELECT coalesce(sum(a.monto_aplicado),0) INTO v_inicial_previa FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago) JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=v_plan_id AND p.id_venta=p_venta JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE a.id_plan_pago=v_plan_id AND a.id_cuota IS NULL AND a.activo AND t.codigo='INICIAL' AND e.codigo='CONFIRMADO';
   END IF;
   IF NOT v_plan.es_vigente OR v_plan.id_moneda<>v_m.id_moneda
     OR v_plan.monto_inicial-v_inicial_previa<>v_m.monto_pendiente_revision
   THEN RAISE EXCEPTION 'INICIAL_INCONSISTENTE|El plan y la inicial no cuadran.'; END IF;
   IF NOT v_inicial_unificada AND (EXISTS (
     SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 c
     WHERE c.id_venta=p_venta AND c.id_pago IS NOT NULL
   ) OR EXISTS (
     SELECT 1 FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     WHERE a.id_plan_pago=v_plan.id_plan_pago AND a.activo AND t.codigo='INICIAL'
   )) THEN RAISE EXCEPTION 'INICIAL_DUPLICADA|Ya hay pagos de inicial por otra vía.'; END IF;
 ELSE
   RAISE EXCEPTION 'MODALIDAD_INCONSISTENTE|Tipo de abono no corresponde con la venta.';
 END IF;

 IF EXISTS (
   SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
   WHERE p.id_venta=p_venta AND p.id_reserva IS NULL AND e.codigo<>'ANULADO'
     AND NOT EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_pago=p.id_pago)
 ) THEN
   RAISE EXCEPTION 'PAGO_PREEXISTENTE|Existe cobro no relacionado a cuotas. Conciliar manualmente.';
 END IF;

 v_codigo_categoria:=CASE WHEN v_m.tipo_abono='CONTADO'
   THEN 'INGRESO_VENTA_LOTE' ELSE 'INGRESO_INICIAL_VENTA' END;
 SELECT cat.id_categoria INTO v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
 WHERE cat.codigo=v_codigo_categoria AND cat.activo AND t.codigo='INGRESO';
 IF v_categoria IS NULL THEN RAISE EXCEPTION 'CATEGORIA_NO_APTA|Categoría de ingreso inexistente.'; END IF;
 SELECT id_estado_pago INTO STRICT v_est_pago FROM public.cfg_estados_pago WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_voucher INTO STRICT v_est_voucher FROM public.cfg_estados_voucher WHERE codigo='APROBADO' AND activo;
 SELECT id_estado_movimiento_financiero INTO STRICT v_est_mov
   FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;

 v_codigo:='PAG-VTA-'||p_venta;
 INSERT INTO public.pag_pagos(
   id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,
   codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro,
   id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   NULL,p_venta,v_plan_id,
   v_est_pago,v_m.id_metodo_pago,v_m.id_moneda,
   v_codigo,v_m.monto_pendiente_revision,
   (p_fecha_operacion::TIMESTAMP AT TIME ZONE 'America/Lima'),v_ref,
   left(COALESCE(p_observaciones,'Cobro de venta validado por Finanzas'),255),
   v_m.id_usuario_registro,p_actor,now()
 ) RETURNING id_pago INTO v_pago;

 INSERT INTO public.pag_vouchers(
   id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
   clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,
   fecha_validacion,id_usuario_validacion,observaciones_validacion,activo
 ) VALUES(
   v_pago,v_est_voucher,'VOU-VTA-'||p_venta,1,v_comp.nombre_archivo,
   v_comp.clave_archivo,v_comp.tipo_mime,v_comp.tamanio_bytes,v_comp.fecha_carga,
   v_m.id_usuario_registro,now(),p_actor,
   'Comprobante original revisado bajo expediente de venta '||p_venta,TRUE
 ) RETURNING id_voucher INTO v_voucher;

 INSERT INTO public.fin_movimientos(
   id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,
   codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,
   id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   v_categoria,p_cuenta,v_est_mov,v_pago,
   'FIN-VTA-'||p_venta,v_m.monto_pendiente_revision,
   (p_fecha_operacion::TIMESTAMP AT TIME ZONE 'America/Lima'),v_ref,
   CASE WHEN v_m.tipo_abono='INICIAL' THEN 'Inicial de lote ' ELSE 'Venta de lote ' END||p_venta,
   left(COALESCE(p_observaciones,'Conciliación de pago aprobado'),500),
   p_actor,p_actor,now()
 ) RETURNING id_movimiento INTO v_mov;

 IF v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' THEN
     v_aplicacion:=sgi_finanzas_privado.sp_fin_aplicar_inicial_precontrato_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,
     v_m.monto_pendiente_revision,'Aplicación de inicial aprobada y conciliada');
   ELSE
     v_aplicacion:=public.sp_fin_aplicar_pago_confirmado_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,
     v_m.monto_pendiente_revision,'Aplicación de inicial aprobada y conciliada');
   END IF;
 END IF;

 UPDATE public.fin_revisiones_comprobantes_venta_v1 SET
   id_pago=v_pago,id_movimiento=v_mov,
   id_usuario_conciliacion=p_actor,fecha_conciliacion=now()
 WHERE id_revision=v_rev.id_revision;

 RETURN jsonb_build_object('estado','CONCILIADO','idVenta',p_venta,
   'idPago',v_pago,'idVoucher',v_voucher,'idMovimiento',v_mov,
   'idAplicacionInicial',v_aplicacion->'idAplicacion','monto',v_m.monto_pendiente_revision,
   'codigoCategoria',v_codigo_categoria);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_fin_conciliar_desglose_venta_v1(p_actor bigint, p_desglose bigint, p_cuenta bigint, p_fecha date, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_d RECORD;v_m RECORD;v_doc RECORD;v_cuenta RECORD;v_plan RECORD;
 v_plan_id BIGINT;v_ref TEXT;v_metodo VARCHAR;v_categoria BIGINT;
 v_est_pago INT;v_est_voucher INT;v_est_mov INT;
 v_pago BIGINT;v_voucher BIGINT;v_mov BIGINT;v_aplicacion JSONB;
 v_codigo_categoria VARCHAR;v_saldo INTEGER;v_count INTEGER;
 v_reserva NUMERIC:=0;v_inicial NUMERIC:=0;
BEGIN
 IF p_actor IS NULL
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.edit para conciliar.'; END IF;
 IF p_desglose IS NULL OR p_desglose<=0 OR p_cuenta IS NULL OR p_cuenta<=0
   OR p_fecha IS NULL OR p_fecha<DATE '2000-01-01'
   OR p_fecha>(now() AT TIME ZONE 'America/Lima')::DATE
   OR length(coalesce(p_observaciones,''))>300
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Fecha o cuenta receptora inválidas.'; END IF;

 -- Mantener el mismo orden de bloqueos que el procedimiento de desglose.
 SELECT d.id_venta INTO v_d FROM public.fin_ventas_desglose_comprobantes_v1 d
 WHERE d.id_desglose=p_desglose;
 IF NOT FOUND THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|Comprobante no disponible.'; END IF;
 SELECT m.id_venta,m.id_usuario_registro,m.estado_revision,m.id_metodo_pago,
    m.monto_pendiente_revision,m.tipo_abono,
    v.id_reserva,v.id_moneda,v.precio_venta,ev.codigo AS estado_venta,
    mv.codigo AS modalidad
 INTO v_m FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 WHERE m.id_venta=v_d.id_venta FOR UPDATE OF m;
 IF EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago m WHERE m.id_venta=v_d.id_venta AND m.id_cuenta_declarada IS NOT NULL AND m.id_cuenta_declarada<>p_cuenta) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta verificada debe coincidir con la declarada.'; END IF;
 IF NOT FOUND OR v_m.estado_revision<>'PENDIENTE'
   OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v_m.id_venta)
   OR p_actor=v_m.id_usuario_registro
 THEN RAISE EXCEPTION 'VENTA_NO_APTA|Requiere venta contratada y revisión aprobada.'; END IF;
 SELECT d.* INTO v_d FROM public.fin_ventas_desglose_comprobantes_v1 d
 WHERE d.id_desglose=p_desglose AND d.id_venta=v_m.id_venta FOR UPDATE;
 IF NOT FOUND OR v_d.estado<>'APROBADO' OR v_d.id_pago IS NOT NULL
 THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|Soporte sin aprobar, ya conciliado o no disponible.'; END IF;
 IF EXISTS(
   SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
   WHERE d.id_venta=v_m.id_venta AND d.estado='OBSERVADO')
 THEN RAISE EXCEPTION 'DESGLOSE_OBSERVADO|Resuelva los soportes observados antes de conciliar.'; END IF;
 IF (SELECT count(*) FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v_m.id_venta)
      <>(SELECT count(*) FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v_m.id_venta)
   OR (SELECT sum(d.monto) FROM public.fin_ventas_desglose_comprobantes_v1 d
       WHERE d.id_venta=v_m.id_venta)<>v_m.monto_pendiente_revision
 THEN RAISE EXCEPTION 'DESGLOSE_INCOMPLETO|La distribución no cubre todos los comprobantes o el total.'; END IF;
 SELECT c.* INTO v_doc FROM public.ven_ventas_comprobantes c
 WHERE c.id_comprobante=v_d.id_comprobante AND c.id_venta=v_d.id_venta FOR UPDATE;
 IF NOT FOUND OR v_doc.estado_revision<>'APROBADO'
 OR NOT EXISTS(
   SELECT 1 FROM storage.objects o
   WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v_doc.clave_archivo
     AND o.archived_at IS NULL AND o.is_delete_marker=FALSE
     AND lower(coalesce(o.metadata->>'mimetype',''))=v_doc.tipo_mime
     AND coalesce((o.metadata->>'size')::BIGINT,0)=v_doc.tamanio_bytes
 )
 THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|El archivo aprobado no está disponible.'; END IF;

 SELECT c.id_cuenta_financiera,c.codigo,c.id_moneda,c.permite_ingresos,
   c.activo,c.fecha_cierre,t.codigo AS tipo
 INTO v_cuenta
 FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera t ON t.id_tipo_cuenta_financiera=c.id_tipo_cuenta_financiera
 WHERE c.id_cuenta_financiera=p_cuenta FOR UPDATE OF c;
 IF NOT FOUND OR NOT v_cuenta.activo OR NOT v_cuenta.permite_ingresos
   OR v_cuenta.fecha_cierre IS NOT NULL OR v_cuenta.codigo ILIKE 'DEMO-%'
   OR v_cuenta.id_moneda<>v_m.id_moneda
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Elija una cuenta receptora real y en la moneda correcta.'; END IF;
 SELECT codigo INTO v_metodo FROM public.cfg_metodos_pago
 WHERE id_metodo_pago=v_m.id_metodo_pago AND activo;
 IF v_metodo NOT IN('TRANSFERENCIA','DEPOSITO','YAPE_PLIN','EFECTIVO')
   OR (v_metodo IN('TRANSFERENCIA','DEPOSITO') AND v_cuenta.tipo<>'BANCO')
   OR (v_metodo='YAPE_PLIN' AND v_cuenta.tipo<>'BILLETERA_DIGITAL')
   OR (v_metodo='EFECTIVO' AND v_cuenta.tipo<>'CAJA')
 THEN RAISE EXCEPTION 'METODO_INCOMPATIBLE|Medio de pago incompatible con la cuenta.'; END IF;
 v_ref:=NULLIF(btrim(v_d.numero_operacion),'');
 IF v_metodo<>'EFECTIVO' AND length(coalesce(v_ref,''))<4
 THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|No se identificó el abono bancario.'; END IF;
 IF v_ref IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(
     'FIN_VENTA:'||v_m.id_moneda::TEXT||':'||lower(v_ref),0));
   IF EXISTS(
     SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago)
     WHERE p.id_moneda=v_m.id_moneda AND ep.codigo='CONFIRMADO'
       AND lower(btrim(coalesce(p.numero_operacion,'')))=lower(v_ref)
   ) THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|Abono ya registrado en una operación.'; END IF;
 END IF;

 IF v_m.modalidad='CONTADO' AND v_m.tipo_abono='CONTADO' THEN
   IF v_m.id_reserva IS NOT NULL THEN
     v_reserva:=CASE WHEN v_m.estado_venta='PENDIENTE' THEN sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(v_m.id_venta,v_m.id_reserva) ELSE public.fn_sep_credito_venta_confirmado_v1(v_m.id_venta,v_m.id_reserva) END;
     IF v_reserva IS NULL THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero el crédito de separación en una cuenta real.'; END IF;
   END IF;
   IF v_m.monto_pendiente_revision<>round(v_m.precio_venta-v_reserva,2)
   THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|El saldo al contado no cuadra con la separación.'; END IF;
 ELSIF v_m.modalidad='FINANCIADA' AND v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' AND sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(v_m.id_venta,v_m.id_reserva) IS NULL
   THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero la separación.'; END IF;
   SELECT pp.id_plan_pago,pp.monto_inicial,pp.id_moneda,pp.es_vigente,e.codigo AS estado_plan
   INTO v_plan FROM public.pag_planes_pago pp
   JOIN public.cfg_estados_plan_pago e ON e.id_estado_plan_pago=pp.id_estado_plan_pago
   WHERE pp.id_venta=v_m.id_venta AND pp.es_vigente FOR UPDATE OF pp;
   IF NOT FOUND OR NOT v_plan.es_vigente OR v_plan.estado_plan<>(CASE WHEN v_m.estado_venta='PENDIENTE' THEN 'PENDIENTE' ELSE 'ACTIVO' END)
     OR v_plan.id_moneda<>v_m.id_moneda
     OR v_plan.monto_inicial<>v_m.monto_pendiente_revision
   THEN RAISE EXCEPTION 'INICIAL_INCONSISTENTE|El cronograma no coincide con la inicial.'; END IF;
   v_plan_id:=v_plan.id_plan_pago;
   -- Nunca utilizar abonos de otras vías como si fueran parte de esta distribución.
   IF EXISTS(
     SELECT 1 FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     WHERE a.id_plan_pago=v_plan_id AND a.activo AND t.codigo='INICIAL'
       AND NOT EXISTS(
         SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
         WHERE d.id_pago=a.id_pago AND d.id_venta=v_m.id_venta AND d.estado='CONCILIADO')
   ) THEN RAISE EXCEPTION 'INICIAL_PREEXISTENTE|Otra vía ya registró una inicial: conciliar manualmente.'; END IF;
 ELSE RAISE EXCEPTION 'MODALIDAD_INCONSISTENTE|El comprobante no coincide con modalidad de venta.'; END IF;

 IF EXISTS(
   SELECT 1 FROM public.pag_pagos p
   JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
   WHERE p.id_venta=v_m.id_venta AND p.id_reserva IS NULL AND ep.codigo<>'ANULADO'
     AND NOT EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_pago=p.id_pago)
     AND NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
       WHERE d.id_pago=p.id_pago AND d.id_venta=v_m.id_venta AND d.estado='CONCILIADO')
 ) THEN RAISE EXCEPTION 'PAGO_PREEXISTENTE|Existe un abono adicional no conciliado con el desglose.'; END IF;

 v_codigo_categoria:=CASE WHEN v_m.tipo_abono='INICIAL'
   THEN 'INGRESO_INICIAL_VENTA' ELSE 'INGRESO_VENTA_LOTE' END;
 SELECT cat.id_categoria INTO v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
 WHERE cat.codigo=v_codigo_categoria AND cat.activo AND t.codigo='INGRESO';
 IF v_categoria IS NULL THEN RAISE EXCEPTION 'CATEGORIA_NO_APTA|No existe categoría contable adecuada.'; END IF;
 SELECT id_estado_pago INTO STRICT v_est_pago FROM public.cfg_estados_pago
 WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_voucher INTO STRICT v_est_voucher FROM public.cfg_estados_voucher
 WHERE codigo='APROBADO' AND activo;
 SELECT id_estado_movimiento_financiero INTO STRICT v_est_mov FROM public.cfg_estados_movimiento_financiero
 WHERE codigo='CONFIRMADO' AND activo;

 INSERT INTO public.pag_pagos(
   id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,
   codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro,
   id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   NULL,v_m.id_venta,v_plan_id,v_est_pago,v_m.id_metodo_pago,v_m.id_moneda,
   'PAG-VTD-'||v_d.id_desglose,v_d.monto,
   p_fecha::TIMESTAMP AT TIME ZONE 'America/Lima',v_ref,
   left(coalesce(p_observaciones,'Conciliación del comprobante de venta'),255),
   v_m.id_usuario_registro,p_actor,now()
 ) RETURNING id_pago INTO v_pago;

 INSERT INTO public.pag_vouchers(
   id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
   clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,
   fecha_validacion,id_usuario_validacion,observaciones_validacion,activo
 ) VALUES(
   v_pago,v_est_voucher,'VOU-VTD-'||v_d.id_desglose,1,v_doc.nombre_archivo,
   v_doc.clave_archivo,v_doc.tipo_mime,v_doc.tamanio_bytes,v_doc.fecha_carga,
   v_m.id_usuario_registro,now(),p_actor,
   'Evidencia individual revisada del desglose de venta',TRUE
 ) RETURNING id_voucher INTO v_voucher;

 INSERT INTO public.fin_movimientos(
   id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,
   codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,
   id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   v_categoria,p_cuenta,v_est_mov,v_pago,
   'FIN-VTD-'||v_d.id_desglose,v_d.monto,
   p_fecha::TIMESTAMP AT TIME ZONE 'America/Lima',v_ref,
   CASE WHEN v_m.tipo_abono='INICIAL' THEN 'Inicial de venta ' ELSE 'Cobro de venta ' END||v_m.id_venta,
   left(coalesce(p_observaciones,'Conciliación bancaria por evidencia'),500),
   p_actor,p_actor,now()
 ) RETURNING id_movimiento INTO v_mov;

 IF v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' THEN
     v_aplicacion:=sgi_finanzas_privado.sp_fin_aplicar_inicial_precontrato_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,v_d.monto,
     'Inicial conciliada por comprobante individual');
   ELSE
     v_aplicacion:=public.sp_fin_aplicar_pago_confirmado_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,v_d.monto,
     'Inicial conciliada por comprobante individual');
   END IF;
 END IF;

 UPDATE public.fin_ventas_desglose_comprobantes_v1 SET
   estado='CONCILIADO',id_pago=v_pago,id_movimiento=v_mov,
   id_cuenta_financiera=p_cuenta,id_conciliador=p_actor,fecha_conciliacion=now()
 WHERE id_desglose=v_d.id_desglose;
 INSERT INTO public.fin_ventas_desglose_eventos_v1(
   id_venta,id_comprobante,id_actor,accion,datos
 ) VALUES(v_d.id_venta,v_d.id_comprobante,p_actor,'CONCILIAR_EVIDENCIA',
   jsonb_build_object('idDesglose',v_d.id_desglose,'idPago',v_pago,'idMovimiento',v_mov,
    'monto',v_d.monto,'numeroOperacion',v_ref,'idCuenta',p_cuenta));

 SELECT count(*) INTO v_count
 FROM public.fin_ventas_desglose_comprobantes_v1
 WHERE id_venta=v_m.id_venta AND estado<>'CONCILIADO';
 IF v_count=0 THEN
   UPDATE public.ven_ventas_medios_pago SET estado_revision='APROBADO'
     WHERE id_venta=v_m.id_venta;
 END IF;
 RETURN jsonb_build_object(
   'estado','CONCILIADO','idVenta',v_d.id_venta,'idDesglose',v_d.id_desglose,
   'idPago',v_pago,'idVoucher',v_voucher,'idMovimiento',v_mov,
   'idAplicacionInicial',v_aplicacion->'idAplicacion','monto',v_d.monto,
   'comprobantesRestantes',v_count,'dineroConfirmado',TRUE
 );
END $function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_cuenta_pago_v3(bigint),sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(bigint),sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),sgi_finanzas_privado.fn_fin_validar_cuenta_declarada_v3(bigint,integer,integer),sgi_finanzas_privado.sp_crm_cuentas_receptoras_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_crm_cuentas_receptoras_v1(bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_opciones_inicial_venta_v2(bigint,varchar,integer),sgi_finanzas_privado.sp_fin_preparar_inicial_venta_v2(bigint,bigint,bigint,numeric,integer,date,varchar,varchar,varchar,bigint),sgi_finanzas_privado.sp_fin_registrar_inicial_venta_v2(bigint,uuid) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
