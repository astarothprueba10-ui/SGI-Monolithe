-- 250: secuencia de pagos en el nuevo portal; los intentos históricos conservan su contrato.
BEGIN;
SET LOCAL lock_timeout='5s';
ALTER TABLE public.pag_cargas_voucher_cuota ADD COLUMN modalidad_portal text CHECK (modalidad_portal IN ('CUOTA','ADELANTO'));
CREATE FUNCTION sgi_finanzas_privado.fn_portal_siguiente_cuota_v1(p_plan bigint)
RETURNS bigint LANGUAGE sql STABLE SET search_path=pg_catalog,public,pg_temp AS $$
 SELECT c.id_cuota FROM public.pag_cuotas c JOIN public.cfg_estados_cuota e USING(id_estado_cuota)
 WHERE c.id_plan_pago=p_plan AND e.codigo NOT IN ('ANULADA','SUSTITUIDA')
 AND sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(p_plan,c.id_cuota,NULL::uuid)>0
 ORDER BY c.numero_cuota,c.id_cuota LIMIT 1
$$;
CREATE FUNCTION sgi_finanzas_privado.sp_portal_cliente_preparar_voucher_secuencia_v1(
 p_actor bigint,p_venta bigint,p_destino varchar,p_cuota bigint,p_monto numeric,p_metodo integer,p_fecha date,p_numero varchar,p_nombre varchar,p_mime varchar,p_bytes bigint,p_cuenta bigint,p_tipo text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE r jsonb; v_carga uuid; v_plan bigint; v_venc date; v_hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_venta_propia_v1(p_actor,p_venta);
 IF p_destino='CUOTA' THEN
 IF p_tipo IS NULL OR p_tipo NOT IN ('CUOTA','ADELANTO') THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Elige el tipo de pago.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('PORTAL-SECUENCIA:'||p_venta,0));
 ELSIF p_destino='INICIAL' AND p_tipo IS DISTINCT FROM 'INICIAL' THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Tipo de pago inválido.';
 END IF;
 r:=sgi_finanzas_privado.sp_portal_cliente_preparar_voucher_cuenta_v1(p_actor,p_venta,p_destino,p_cuota,p_monto,p_metodo,p_fecha,p_numero,p_nombre,p_mime,p_bytes,p_cuenta);
 IF p_destino='CUOTA' THEN
 v_carga:=(r->>'idCarga')::uuid;
 SELECT c.id_plan_pago,q.fecha_vencimiento INTO STRICT v_plan,v_venc FROM public.pag_cargas_voucher_cuota c JOIN public.pag_cuotas q USING(id_cuota) WHERE c.id_carga=v_carga;
 IF p_cuota IS DISTINCT FROM sgi_finanzas_privado.fn_portal_siguiente_cuota_v1(v_plan) THEN RAISE EXCEPTION 'PORTAL_PAGO_DUPLICADO|Solo puedes pagar la próxima cuota disponible.'; END IF;
 IF (p_tipo='CUOTA' AND v_hoy<v_venc-7) OR (p_tipo='ADELANTO' AND v_hoy>=v_venc-7) THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|La cuota corresponde a otra modalidad de pago.'; END IF;
 UPDATE public.pag_cargas_voucher_cuota SET modalidad_portal=p_tipo WHERE id_carga=v_carga;
 END IF;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_portal_siguiente_cuota_v1(bigint),
 sgi_finanzas_privado.sp_portal_cliente_preparar_voucher_secuencia_v1(bigint,bigint,varchar,bigint,numeric,integer,date,varchar,varchar,varchar,bigint,bigint,text)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_portal_cliente_preparar_voucher_secuencia_v1(bigint,bigint,varchar,bigint,numeric,integer,date,varchar,varchar,varchar,bigint,bigint,text) TO sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_registrar_voucher_v1(p_actor bigint, p_id_carga uuid, p_destino character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  r record;
  v_moneda integer;
  v_saldo numeric;
  v_estado_pago integer;
  v_estado_voucher integer;
  v_pago bigint;
  v_voucher bigint;
  v_estado_actual text;
  v_pago_actual text;
BEGIN
  v_resumen:=public.sp_portal_cliente_resumen_v1(p_actor);
  IF p_id_carga IS NULL OR p_destino IS NULL OR p_destino NOT IN ('CUOTA','INICIAL')
  THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Referencia de carga inválida.'; END IF;

  -- Mismo orden de bloqueo que revisiones de Finanzas: CUOTA/PLAN -> CARGA.
  IF p_destino='CUOTA' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('PORTAL-SECUENCIA:'||c.id_venta,0)) FROM public.pag_cargas_voucher_cuota c WHERE c.id_carga=p_id_carga AND c.id_actor=p_actor;
    PERFORM 1 FROM public.pag_cuotas
      WHERE id_cuota=(SELECT id_cuota FROM public.pag_cargas_voucher_cuota
                      WHERE id_carga=p_id_carga) FOR UPDATE;
    SELECT id_carga,id_actor,id_venta,id_plan_pago,id_cuota,monto,
      id_metodo_pago,fecha_operacion,numero_operacion,nombre_archivo,
      tipo_mime,tamanio_bytes,clave_archivo,expira_en,id_pago,id_voucher,id_cuenta_declarada,modalidad_portal
    INTO r FROM public.pag_cargas_voucher_cuota
    WHERE id_carga=p_id_carga FOR UPDATE;
  ELSE
    PERFORM 1 FROM public.pag_planes_pago
      WHERE id_plan_pago=(SELECT id_plan_pago FROM public.pag_cargas_voucher_inicial_v1
                          WHERE id_carga=p_id_carga) FOR UPDATE;
    SELECT id_carga,id_actor,id_venta,id_plan_pago,NULL::bigint AS id_cuota,monto,
      id_metodo_pago,fecha_operacion,numero_operacion,nombre_archivo,
      tipo_mime,tamanio_bytes,clave_archivo,expira_en,id_pago,id_voucher,id_cuenta_declarada,NULL::text AS modalidad_portal
    INTO r FROM public.pag_cargas_voucher_inicial_v1
    WHERE id_carga=p_id_carga FOR UPDATE;
  END IF;
  IF NOT FOUND OR r.id_actor<>p_actor OR NOT EXISTS(
    SELECT 1 FROM jsonb_array_elements(v_resumen->'operaciones') o(value)
    WHERE (o.value->>'id_venta')::bigint=r.id_venta
  ) THEN
    RAISE EXCEPTION 'PORTAL_CARGA_NO_AUTORIZADA|Carga no autorizada.'; END IF;

  IF r.id_pago IS NOT NULL THEN
    SELECT ep.codigo,ev.codigo INTO v_pago_actual,v_estado_actual
    FROM public.pag_pagos p
    JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
    JOIN public.pag_vouchers v ON v.id_voucher=r.id_voucher AND v.id_pago=p.id_pago
    JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
    WHERE p.id_pago=r.id_pago;
    RETURN jsonb_build_object(
      'idPago',r.id_pago,'idVoucher',r.id_voucher,
      'destino',p_destino,'estadoPago',v_pago_actual,
      'estadoVoucher',v_estado_actual,'saldoAplicado',0,'reutilizado',true);
  END IF;
  IF r.expira_en<now() THEN
    RAISE EXCEPTION 'PORTAL_CARGA_EXPIRADA|Vuelva a seleccionar el archivo.'; END IF;
  IF r.clave_archivo !~
      '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
    OR NOT EXISTS(
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id='vouchers-ventas-private'
        AND o.name=r.clave_archivo
        AND o.archived_at IS NULL AND o.is_delete_marker=false
        AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
        AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes
        AND r.tamanio_bytes BETWEEN 1 AND 5242880)
  THEN RAISE EXCEPTION 'PORTAL_ARCHIVO_NO_EXISTE|Archivo pendiente de carga o no coincide.'; END IF;

  SELECT pp.id_moneda INTO v_moneda
  FROM public.pag_planes_pago pp
  JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
     AND ep.codigo='ACTIVO'
  WHERE pp.id_plan_pago=r.id_plan_pago AND pp.id_venta=r.id_venta AND pp.es_vigente
    AND EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
      WHERE ct.id_venta=r.id_venta AND ec.codigo='VIGENTE' AND ct.fecha_firma IS NOT NULL);
  IF v_moneda IS NULL THEN
    RAISE EXCEPTION 'PORTAL_PLAN_NO_AUTORIZADO|El plan dejó de estar activo.'; END IF;
  IF p_destino='CUOTA' THEN
    IF NOT EXISTS(SELECT 1 FROM public.pag_cuotas c
        JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
        WHERE c.id_cuota=r.id_cuota AND c.id_plan_pago=r.id_plan_pago
          AND ec.codigo<>'ANULADA')
    THEN RAISE EXCEPTION 'PORTAL_CUOTA_NO_AUTORIZADA|Cuota ya no disponible.'; END IF;
    -- La cuota ya está bloqueada FOR UPDATE; repetir el control después de la carga.
    v_saldo:=sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(r.id_plan_pago,r.id_cuota,p_id_carga);
    IF v_saldo IS NULL THEN RAISE EXCEPTION 'PORTAL_PAGO_DUPLICADO|Ya existe un pago en revisión para esta cuota.'; END IF;
    IF r.modalidad_portal IS NOT NULL AND r.id_cuota IS DISTINCT FROM sgi_finanzas_privado.fn_portal_siguiente_cuota_v1(r.id_plan_pago) THEN RAISE EXCEPTION 'PORTAL_PAGO_DUPLICADO|La próxima cuota disponible cambió. Vuelve a consultar antes de enviar.'; END IF;
  ELSE
    SELECT greatest(0,pp.monto_inicial-coalesce((
      SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a
      JOIN public.cfg_tipos_aplicacion_pago ta
        ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND ta.codigo='INICIAL'
      JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=pp.id_plan_pago
      JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago AND ep.codigo='CONFIRMADO'
      WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo
    ),0))
    INTO v_saldo FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=r.id_plan_pago;
  END IF;
  IF v_saldo IS NULL OR r.monto>v_saldo OR v_saldo<=0 THEN
    RAISE EXCEPTION 'PORTAL_MONTO_INVALIDO|El importe ya no corresponde al saldo.'; END IF;
  -- Las cargas nuevas tienen cuenta declarada; las antiguas conservan su contrato.
  IF r.id_cuenta_declarada IS NOT NULL THEN
    PERFORM sgi_finanzas_privado.fn_portal_cuenta_receptora_validar_v1(r.id_cuenta_declarada,v_moneda,r.id_metodo_pago);
    IF p_destino='CUOTA' AND r.monto IS DISTINCT FROM v_saldo THEN
      RAISE EXCEPTION 'PORTAL_MONTO_INVALIDO|El saldo de la cuota cambió; revise antes de registrar.'; END IF;
  END IF;
  IF r.numero_operacion IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtextextended(
      'CUOTA:'||r.id_venta||':'||r.id_metodo_pago||':'||lower(r.numero_operacion),0));
    IF EXISTS (
      SELECT 1 FROM public.pag_pagos p
      JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
      WHERE p.id_venta=r.id_venta AND p.id_metodo_pago=r.id_metodo_pago
        AND lower(btrim(p.numero_operacion))=lower(r.numero_operacion)
        AND ep.codigo<>'ANULADO'
    ) THEN RAISE EXCEPTION 'PORTAL_PAGO_DUPLICADO|Número de operación ya registrado.'; END IF;
  END IF;

  SELECT id_estado_pago INTO STRICT v_estado_pago
    FROM public.cfg_estados_pago WHERE codigo='REGISTRADO' AND activo;
  SELECT id_estado_voucher INTO STRICT v_estado_voucher
    FROM public.cfg_estados_voucher WHERE codigo='PENDIENTE' AND activo;

  INSERT INTO public.pag_pagos(
    id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,
    codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro,id_cuenta_declarada
  ) VALUES(
    NULL,r.id_venta,r.id_plan_pago,v_estado_pago,r.id_metodo_pago,v_moneda,
    CASE WHEN p_destino='CUOTA' THEN 'PAG-CUO-' ELSE 'PAG-INI-' END
       ||replace(r.id_carga::text,'-',''),
    r.monto,(r.fecha_operacion+time '12:00') AT TIME ZONE 'America/Lima',
    r.numero_operacion,
    CASE WHEN p_destino='CUOTA' THEN 'Voucher pendiente para cuota '||r.id_cuota
      ELSE 'Voucher pendiente para inicial adicional' END,
    p_actor,r.id_cuenta_declarada
  ) RETURNING id_pago INTO v_pago;

  INSERT INTO public.pag_vouchers(
    id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
    clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,activo
  ) VALUES(
    v_pago,v_estado_voucher,
    (CASE WHEN p_destino='CUOTA' THEN 'VOU-CUO-' ELSE 'VOU-INI-' END)
      ||replace(r.id_carga::text,'-',''),
    1,r.nombre_archivo,r.clave_archivo,r.tipo_mime,r.tamanio_bytes,
    now(),p_actor,true
  ) RETURNING id_voucher INTO v_voucher;

  IF p_destino='CUOTA' THEN
    UPDATE public.pag_cargas_voucher_cuota
      SET id_pago=v_pago,id_voucher=v_voucher WHERE id_carga=p_id_carga;
  ELSE
    UPDATE public.pag_cargas_voucher_inicial_v1
      SET id_pago=v_pago,id_voucher=v_voucher WHERE id_carga=p_id_carga;
  END IF;

  RETURN jsonb_build_object(
    'idPago',v_pago,'idVoucher',v_voucher,
    'destino',p_destino,'estadoPago','REGISTRADO',
    'estadoVoucher','PENDIENTE','saldoAplicado',0,'reutilizado',false);
END;
$function$;
COMMIT;
