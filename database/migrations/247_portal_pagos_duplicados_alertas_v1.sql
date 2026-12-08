-- 247: evitar vouchers concurrentes para la misma cuota y suprimir alertas históricas.
-- No cambia saldos, estados ni privilegios. Preserva la idempotencia de la carga existente.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_alertas_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_crono jsonb;
 v_vouchers jsonb;
 v_docs jsonb;
 v_items jsonb;
BEGIN
 -- No leer notificaciones RRHH ni las generadas en fechas anteriores:
 -- las alertas dependen siempre de saldos y estados actuales del propio plan.
 v_crono:=public.sp_portal_cliente_cronograma_v1(p_actor);
 v_vouchers:=public.sp_portal_cliente_vouchers_v1(p_actor);
 v_docs:=public.sp_portal_cliente_documentos_v1(p_actor);
 WITH fuentes AS (
  SELECT
   'CUOTA_'||(q.value->>'estadoCalculado')||':'||(q.value->>'idCuota') AS id,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'CUOTA_VENCIDA'
        ELSE 'CUOTA_PROXIMA' END tipo,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'critico'
        ELSE 'atencion' END nivel,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 'Cuota vencida'
        ELSE 'Próximo vencimiento' END titulo,
   'Compra '||(op.value->>'codigoVenta')||', cuota '||(q.value->>'numero')||
     ': saldo S/ '||to_char(((q.value->>'saldoCuota'))::numeric,'FM999999999.00')||
     ', vence el '||(q.value->>'fechaVencimiento')||'.' AS detalle,
   '/portal/cronograma'::text ruta,'Ver cronograma'::text accion,
   CASE WHEN ((q.value->>'cuotaAtrasada'))::boolean THEN 1 ELSE 3 END prioridad,
   (q.value->>'fechaVencimiento') AS fecha_evento
  FROM jsonb_array_elements(v_crono->'items') op(value)
  CROSS JOIN LATERAL jsonb_array_elements(op.value->'cuotas') q(value)
  WHERE ((q.value->>'saldoCuota'))::numeric>0
    AND (((q.value->>'cuotaAtrasada'))::boolean
         OR ((q.value->>'proxima7Dias'))::boolean)
  UNION ALL
  SELECT 'VOUCHER:'||(v.value->>'idVoucher'),
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'VOUCHER_RECHAZADO'
        ELSE 'VOUCHER_PENDIENTE' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'critico' ELSE 'info' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 'Voucher rechazado'
        ELSE 'Voucher en revisión' END,
   'Compra '||(v.value->>'codigoVenta')||CASE WHEN v.value->>'destino'='CUOTA' THEN ', cuota '||coalesce(v.value->>'numeroCuota','') WHEN v.value->>'destino'='INICIAL' THEN ', inicial' ELSE '' END||': '||
     CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO'
       THEN 'Finanzas rechazó el comprobante. '||
          coalesce(nullif((v.value->>'motivoRechazo'),''),'Revise el expediente.')
       ELSE 'El comprobante fue recibido y no reduce el saldo hasta su aplicación.' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN '/portal/pagos?reintento='||(v.value->>'idVoucher') ELSE '/portal/pagos' END,
   CASE WHEN v.value->>'estadoVoucher'='RECHAZADO' THEN 'Registrar nuevo comprobante' ELSE 'Ver comprobantes' END,
   CASE WHEN (v.value->>'estadoVoucher')='RECHAZADO' THEN 2 ELSE 4 END,
   coalesce(v.value->>'fechaRevision',v.value->>'fechaRegistro')
  FROM jsonb_array_elements(v_vouchers->'comprobantes') v(value)
  WHERE (v.value->>'estadoVoucher') IN ('PENDIENTE','RECHAZADO')
  AND v.value->>'destino'<>'PREPAGO'
  AND (v.value->>'estadoVoucher'<>'RECHAZADO' OR NOT EXISTS (
    SELECT 1 FROM jsonb_array_elements(v_vouchers->'comprobantes') n(value)
    WHERE n.value->>'idVenta'=v.value->>'idVenta'
      AND n.value->>'idPlan'=v.value->>'idPlan'
      AND n.value->>'destino'=v.value->>'destino'
      AND (v.value->>'destino'='INICIAL' OR n.value->>'idCuota'=v.value->>'idCuota')
      AND n.value->>'idVoucher'<>v.value->>'idVoucher'
      AND (n.value->>'estadoVoucher'='PENDIENTE' OR (n.value->>'idVoucher')::bigint>(v.value->>'idVoucher')::bigint)
  ))
  AND ((v.value->>'estadoVoucher')='PENDIENTE' OR EXISTS (
   SELECT 1 FROM jsonb_array_elements(v_vouchers->'operaciones') op(value)
   WHERE op.value->>'idVenta'=v.value->>'idVenta' AND op.value->>'idPlan'=v.value->>'idPlan' AND (op.value->>'planActivo')::boolean
     AND op.value->>'idPlan'=v.value->>'idPlan'
     AND ((v.value->>'destino'='INICIAL' AND (op.value->>'saldoInicial')::numeric>0)
     OR (v.value->>'destino'='CUOTA' AND EXISTS(SELECT 1 FROM jsonb_array_elements(op.value->'cuotas') c(value)
           WHERE c.value->>'idCuota'=v.value->>'idCuota' AND (c.value->>'saldo')::numeric>0 AND NOT coalesce((c.value->>'enRevision')::boolean,false))))
  ))
  UNION ALL
  SELECT 'ATENCION_PREPAGO:'||a.id_solicitud::text||':'||a.version_revision::text,
    'ATENCION_PREPAGO',CASE WHEN a.estado='REQUIERE_INFORMACION' THEN 'atencion' ELSE 'info' END,
    CASE a.estado WHEN 'RECIBIDA' THEN 'Consulta de amortización recibida' WHEN 'EN_REVISION' THEN 'Consulta en revisión'
      WHEN 'REQUIERE_INFORMACION' THEN 'Finanzas solicita información' WHEN 'ATENDIDA' THEN 'Atención de amortización finalizada' ELSE 'Atención de amortización cancelada' END,
    'Compra '||v.codigo||': '||coalesce(nullif(btrim(a.mensaje_finanzas),''),'Consulta el estado de tu solicitud.')||' No constituye confirmación de pago.',
    '/portal/cronograma?venta='||a.id_venta::text,'Ver atención',CASE WHEN a.estado='REQUIERE_INFORMACION' THEN 2 ELSE 4 END,
    to_char(a.actualizado_en AT TIME ZONE 'America/Lima','YYYY-MM-DD')
  FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
  WHERE a.id_actor=p_actor AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_crono->'items') o(value) WHERE o.value->>'idVenta'=a.id_venta::text)
    AND (a.estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION') OR a.actualizado_en>=now()-interval '30 days')
  UNION ALL
  SELECT 'OPERACION_PREPAGO:'||a.id_solicitud::text||':'||e.id_carga::text||':'||s.estado,
    'OPERACION_PREPAGO',CASE WHEN s.estado IN ('OBSERVADA','RECHAZADA','RECTIFICADA') THEN 'atencion' ELSE 'info' END,
    CASE s.estado WHEN 'APLICADA' THEN 'Amortización aprobada y aplicada' WHEN 'RECTIFICADA' THEN 'Amortización rectificada'
      WHEN 'OBSERVADA' THEN 'Comprobante de amortización observado' WHEN 'RECHAZADA' THEN 'Comprobante de amortización rechazado'
      WHEN 'VERIFICADA' THEN 'Comprobante verificado, pendiente de aplicación' ELSE 'Comprobante de amortización recibido' END,
    'Compra '||v.codigo||': '||CASE WHEN s.estado='APLICADA' THEN 'Consulta tu cronograma actualizado.'
      WHEN s.estado='RECTIFICADA' THEN 'Consulta el estado actualizado de tu financiamiento.'
      ELSE coalesce(nullif(btrim(e.mensaje),''),'Consulta el estado de tu comprobante.')||' El comprobante por sí solo no reduce el saldo.' END,
    '/portal/cronograma?venta='||a.id_venta::text,'Ver amortización',
    CASE WHEN s.estado IN ('OBSERVADA','RECHAZADA','RECTIFICADA') THEN 2 ELSE 4 END,
    to_char(s.fecha AT TIME ZONE 'America/Lima','YYYY-MM-DD')
  FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
  JOIN LATERAL (SELECT z.id_carga,z.estado,z.mensaje,z.recibido_en,z.revisado_en FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 z
   WHERE z.id_solicitud=a.id_solicitud AND z.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA') ORDER BY z.numero_version DESC LIMIT 1) e ON true
  LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x ON x.id_solicitud=a.id_solicitud
  LEFT JOIN sgi_finanzas_privado.pag_rectificaciones_prepago_v1 r ON r.id_solicitud=a.id_solicitud
  CROSS JOIN LATERAL (SELECT CASE WHEN r.id_solicitud IS NOT NULL THEN 'RECTIFICADA' WHEN x.id_solicitud IS NOT NULL THEN 'APLICADA' ELSE e.estado END estado,
   coalesce(r.creado_en,x.creado_en,e.revisado_en,e.recibido_en) fecha) s
  WHERE a.id_actor=p_actor AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_crono->'items') o(value) WHERE o.value->>'idVenta'=a.id_venta::text)
    AND (s.estado IN ('RECIBIDA','OBSERVADA','VERIFICADA') OR s.fecha>=now()-interval '30 days')
  UNION ALL
  SELECT 'DOCUMENTO:'||(d.value->>'tipo')||':'||(d.value->>'idDocumento'),
    'DOCUMENTO_PUBLICADO','info','Documento disponible',
    'Compra '||(d.value->>'codigoVenta')||': '||(d.value->>'nombre')||
      ' publicado para consulta privada.',
    '/portal/documentos','Ver documentos',5,(d.value->>'fechaPublicacion')
  FROM jsonb_array_elements(v_docs->'items') d(value)
  WHERE ((d.value->>'fechaPublicacion'))::date
    BETWEEN (now() AT TIME ZONE 'America/Lima')::date-7
        AND (now() AT TIME ZONE 'America/Lima')::date
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id',f.id,'tipo',f.tipo,'nivel',f.nivel,
   'titulo',f.titulo,'detalle',f.detalle,'ruta',f.ruta,'accion',f.accion,'fechaEvento',f.fecha_evento
 ) ORDER BY f.prioridad,f.fecha_evento,f.id),'[]'::jsonb)
 INTO v_items FROM (SELECT * FROM fuentes ORDER BY prioridad,fecha_evento,id LIMIT 100) f;
 RETURN jsonb_build_object('items',v_items,'total',jsonb_array_length(v_items),
   'fechaCorte',v_crono->>'fechaCorte',
   'fuente','CRONOGRAMA_VOUCHERS_DOCUMENTOS_REALES');
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_portal_cliente_preparar_voucher_v1(p_actor bigint, p_venta bigint, p_destino character varying, p_cuota bigint, p_monto numeric, p_metodo integer, p_fecha date, p_numero character varying, p_nombre character varying, p_mime character varying, p_bytes bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_plan bigint;
  v_lote bigint;
  v_saldo numeric;
  v_carga uuid:=gen_random_uuid();
  v_ext text;
  v_clave text;
  v_numero varchar;
BEGIN
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);
  IF p_destino IS NULL OR p_destino NOT IN ('CUOTA','INICIAL')
    OR p_venta IS NULL OR p_venta<=0
    OR (p_destino='CUOTA' AND (p_cuota IS NULL OR p_cuota<=0))
    OR (p_destino='INICIAL' AND p_cuota IS NOT NULL)
    OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
    OR p_metodo IS NULL OR p_metodo<=0
    OR p_fecha IS NULL
    OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date
    OR p_fecha<(now() AT TIME ZONE 'America/Lima')::date-365
    OR p_mime IS NULL OR p_mime NOT IN ('application/pdf','image/jpeg','image/png','image/webp')
    OR p_bytes IS NULL OR p_bytes NOT BETWEEN 1 AND 5242880
    OR p_nombre IS NULL OR length(btrim(p_nombre)) NOT BETWEEN 1 AND 180
    OR p_nombre ~ '[[:cntrl:]/]' OR strpos(p_nombre,chr(92))>0
    OR length(coalesce(p_numero,''))>100
  THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Revise el pago y el comprobante.'; END IF;
  IF (p_mime='application/pdf' AND lower(p_nombre) !~ '\.pdf$')
    OR (p_mime='image/jpeg' AND lower(p_nombre) !~ '\.(jpg|jpeg)$')
    OR (p_mime='image/png' AND lower(p_nombre) !~ '\.png$')
    OR (p_mime='image/webp' AND lower(p_nombre) !~ '\.webp$')
  THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Extensión y tipo MIME distintos.'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago
      WHERE id_metodo_pago=p_metodo AND activo)
  THEN RAISE EXCEPTION 'PORTAL_DATOS_INVALIDOS|Medio de pago no disponible.'; END IF;

  -- El usuario puede proporcionar un identificador de su propia venta/cuota,
  -- pero nunca utilizar el de otro comprador; el plan viene del resumen SQL.
  SELECT (o.value->'financiamiento'->>'idPlanPago')::bigint
  INTO v_plan
  FROM jsonb_array_elements(v_resumen->'operaciones') o(value)
  WHERE (o.value->>'id_venta')::bigint=p_venta LIMIT 1;
  IF v_plan IS NULL THEN
    RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|La compra no admite esta carga.'; END IF;
  SELECT venta.id_lote INTO v_lote
  FROM public.pag_planes_pago pp
  JOIN public.cfg_estados_plan_pago estado ON estado.id_estado_plan_pago=pp.id_estado_plan_pago
    AND estado.codigo='ACTIVO'
  JOIN public.ven_ventas venta ON venta.id_venta=pp.id_venta
  WHERE pp.id_plan_pago=v_plan AND pp.id_venta=p_venta AND pp.es_vigente
    AND EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
      WHERE ct.id_venta=p_venta AND ec.codigo='VIGENTE' AND ct.fecha_firma IS NOT NULL);
  IF v_lote IS NULL THEN
    RAISE EXCEPTION 'PORTAL_PLAN_NO_AUTORIZADO|Contrato o plan no vigente.'; END IF;

  IF p_destino='CUOTA' THEN
    IF NOT EXISTS(SELECT 1 FROM public.pag_cuotas c
      JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
      WHERE c.id_cuota=p_cuota AND c.id_plan_pago=v_plan AND ec.codigo<>'ANULADA')
    THEN RAISE EXCEPTION 'PORTAL_CUOTA_NO_AUTORIZADA|La cuota no pertenece al plan.'; END IF;
    -- Reutilizar el control de Finanzas, incluidos cobros agrupados y confirmados sin imputar.
    PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=p_cuota FOR UPDATE;
    v_saldo:=sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(v_plan,p_cuota,NULL::uuid);
    IF v_saldo IS NULL THEN RAISE EXCEPTION 'PORTAL_PAGO_DUPLICADO|La cuota tiene un pago en revisión o no está disponible.'; END IF;
  ELSE
    SELECT greatest(0,pp.monto_inicial-coalesce((
      SELECT sum(a.monto_aplicado)
      FROM public.pag_aplicaciones_pago a
      JOIN public.cfg_tipos_aplicacion_pago ta
        ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND ta.codigo='INICIAL'
      JOIN public.pag_pagos pago ON pago.id_pago=a.id_pago AND pago.id_plan_pago=pp.id_plan_pago
      JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pago.id_estado_pago
        AND ep.codigo='CONFIRMADO'
      WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo
    ),0))
    INTO v_saldo FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=v_plan;
  END IF;
  IF v_saldo IS NULL OR v_saldo<=0 OR p_monto>v_saldo
  THEN RAISE EXCEPTION 'PORTAL_MONTO_INVALIDO|El importe excede el saldo pendiente.'; END IF;

  v_numero:=nullif(btrim(p_numero),'');
  v_ext:=CASE p_mime WHEN 'application/pdf' THEN 'pdf'
    WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' ELSE 'webp' END;
  v_clave:='ventas/p-'||p_venta||'/l-'||v_lote||'/'||v_carga::text||'.'||v_ext;
  IF p_destino='CUOTA' THEN
    INSERT INTO public.pag_cargas_voucher_cuota(
      id_carga,id_actor,id_venta,id_plan_pago,id_cuota,monto,id_metodo_pago,
      fecha_operacion,numero_operacion,nombre_archivo,tipo_mime,tamanio_bytes,
      clave_archivo,expira_en
    ) VALUES(
      v_carga,p_actor,p_venta,v_plan,p_cuota,p_monto,p_metodo,
      p_fecha,v_numero,btrim(p_nombre),p_mime,p_bytes,
      v_clave,now()+interval '30 minutes');
  ELSE
    INSERT INTO public.pag_cargas_voucher_inicial_v1(
      id_carga,id_actor,id_venta,id_plan_pago,monto,id_metodo_pago,
      fecha_operacion,numero_operacion,nombre_archivo,tipo_mime,tamanio_bytes,
      clave_archivo,expira_en
    ) VALUES(
      v_carga,p_actor,p_venta,v_plan,p_monto,p_metodo,
      p_fecha,v_numero,btrim(p_nombre),p_mime,p_bytes,
      v_clave,now()+interval '30 minutes');
  END IF;
  RETURN jsonb_build_object(
    'idCarga',v_carga,'bucket','vouchers-ventas-private',
    'claveArchivo',v_clave,'tipoMime',p_mime,
    'maxBytes',5242880,'expiresInSeconds',1800,
    'destino',p_destino,'saldoDestino',v_saldo);
END;
$function$;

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
    PERFORM 1 FROM public.pag_cuotas
      WHERE id_cuota=(SELECT id_cuota FROM public.pag_cargas_voucher_cuota
                      WHERE id_carga=p_id_carga) FOR UPDATE;
    SELECT id_carga,id_actor,id_venta,id_plan_pago,id_cuota,monto,
      id_metodo_pago,fecha_operacion,numero_operacion,nombre_archivo,
      tipo_mime,tamanio_bytes,clave_archivo,expira_en,id_pago,id_voucher
    INTO r FROM public.pag_cargas_voucher_cuota
    WHERE id_carga=p_id_carga FOR UPDATE;
  ELSE
    PERFORM 1 FROM public.pag_planes_pago
      WHERE id_plan_pago=(SELECT id_plan_pago FROM public.pag_cargas_voucher_inicial_v1
                          WHERE id_carga=p_id_carga) FOR UPDATE;
    SELECT id_carga,id_actor,id_venta,id_plan_pago,NULL::bigint AS id_cuota,monto,
      id_metodo_pago,fecha_operacion,numero_operacion,nombre_archivo,
      tipo_mime,tamanio_bytes,clave_archivo,expira_en,id_pago,id_voucher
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
    codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro
  ) VALUES(
    NULL,r.id_venta,r.id_plan_pago,v_estado_pago,r.id_metodo_pago,v_moneda,
    CASE WHEN p_destino='CUOTA' THEN 'PAG-CUO-' ELSE 'PAG-INI-' END
       ||replace(r.id_carga::text,'-',''),
    r.monto,(r.fecha_operacion+time '12:00') AT TIME ZONE 'America/Lima',
    r.numero_operacion,
    CASE WHEN p_destino='CUOTA' THEN 'Voucher pendiente para cuota '||r.id_cuota
      ELSE 'Voucher pendiente para inicial adicional' END,
    p_actor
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
        'idCuota',c.id_cuota,'numero',c.numero_cuota,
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
    'idVoucher',v.id_voucher,'codigoVoucher',v.codigo,
    'idVenta',p.id_venta,'codigoVenta',venta.codigo,
    'destino',c.destino,'numeroCuota',q.numero_cuota,'idCuota',q.id_cuota,'idPlan',p.id_plan_pago,
    'estadoPrepago',CASE WHEN c.destino='PREPAGO' THEN (SELECT a.estado FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x USING(id_solicitud) WHERE x.id_pago=p.id_pago) END,
    'monto',p.monto,'metodoPago',mp.nombre,
    'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRegistro',to_char(v.fecha_carga AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
    'fechaRevision',CASE WHEN v.fecha_validacion IS NULL THEN NULL
      ELSE to_char(v.fecha_validacion AT TIME ZONE 'America/Lima','YYYY-MM-DD') END,
    'estadoVoucher',ev.codigo,'estadoPago',ep.codigo,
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

  RETURN jsonb_build_object(
    'operaciones',v_operaciones,'metodos',v_metodos,
    'comprobantes',v_comprobantes,'total',jsonb_array_length(v_comprobantes),
    'moneda','PEN',
    'advertencia','Registrar un voucher no acredita ni descuenta una cuota. Finanzas revisa el archivo y solo las aplicaciones confirmadas reducen el saldo.'
  );
END;
$function$;

COMMIT;
