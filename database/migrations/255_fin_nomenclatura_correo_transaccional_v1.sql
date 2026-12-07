-- 255: códigos persistidos de Portal Cliente, alias históricos privados, correo estrictamente transaccional.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_codigo_fin_v1(p_tipo text,p_concepto text,p_id bigint,p_fecha timestamptz)
RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path=pg_catalog AS $$
 SELECT p_tipo||'-'||p_concepto||'-'||to_char(p_fecha AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p_id::text,greatest(6,length(p_id::text)),'0')
$$;
CREATE TABLE sgi_finanzas_privado.codigos_fin_historicos_v1(
 tipo text NOT NULL CHECK(tipo IN ('PAG','VOU')), id_entidad bigint NOT NULL,
 codigo_anterior text NOT NULL,codigo_canonico text NOT NULL, registrado_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(tipo,id_entidad,codigo_anterior), UNIQUE(tipo,codigo_anterior)
);
ALTER TABLE sgi_finanzas_privado.codigos_fin_historicos_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.codigos_fin_historicos_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
INSERT INTO sgi_finanzas_privado.codigos_fin_historicos_v1(tipo,id_entidad,codigo_anterior,codigo_canonico)
SELECT 'PAG',id_pago,codigo,sgi_finanzas_privado.fn_codigo_fin_v1('PAG',split_part(codigo,'-',2),id_pago,fecha_creacion)
FROM public.pag_pagos WHERE codigo ~ '^PAG-(CUO|INI)-[0-9a-fA-F]{32}$'
UNION ALL
SELECT 'VOU',id_voucher,codigo,sgi_finanzas_privado.fn_codigo_fin_v1('VOU',split_part(codigo,'-',2),id_voucher,fecha_creacion)
FROM public.pag_vouchers WHERE codigo ~ '^VOU-(CUO|INI)-[0-9a-fA-F]{32}$';
UPDATE public.pag_pagos p SET codigo=h.codigo_canonico FROM sgi_finanzas_privado.codigos_fin_historicos_v1 h WHERE h.tipo='PAG' AND h.id_entidad=p.id_pago AND p.codigo=h.codigo_anterior;
UPDATE public.pag_vouchers v SET codigo=h.codigo_canonico FROM sgi_finanzas_privado.codigos_fin_historicos_v1 h WHERE h.tipo='VOU' AND h.id_entidad=v.id_voucher AND v.codigo=h.codigo_anterior;
UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET codigo_pago=p.codigo FROM public.pag_pagos p WHERE p.id_pago=a.id_pago AND a.estado='PENDIENTE' AND a.codigo_pago IS DISTINCT FROM p.codigo;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_codigo_fin_v1(text,text,bigint,timestamptz) FROM PUBLIC,anon,authenticated;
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

  UPDATE public.pag_pagos SET codigo=sgi_finanzas_privado.fn_codigo_fin_v1('PAG',CASE WHEN p_destino='CUOTA' THEN 'CUO' ELSE 'INI' END,id_pago,fecha_creacion) WHERE id_pago=v_pago;
  UPDATE public.pag_vouchers SET codigo=sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN p_destino='CUOTA' THEN 'CUO' ELSE 'INI' END,id_voucher,fecha_creacion) WHERE id_voucher=v_voucher;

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
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_cronograma_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_resumen jsonb;
  v_operacion jsonb;
  v_items jsonb := '[]'::jsonb;
  v_cuotas jsonb;
  v_movimientos jsonb;
  v_estados jsonb;
  v_plan bigint;
  v_fin jsonb;
  v_reserva_confirmada numeric;
  v_plan_estado text;
  v_venta bigint;
  v_fecha_corte date := (now() AT TIME ZONE 'America/Lima')::date;
BEGIN
  -- Valida identidad, rol CLIENTE activo, cuenta habilitada y titularidad.
  -- Reutiliza la selección del plan activo y contrato vigente firmado.
  v_resumen := public.sp_portal_cliente_resumen_v1(p_actor);

  FOR v_operacion IN
    SELECT DISTINCT ON ((x.value->>'id_venta')::bigint) x.value
    FROM jsonb_array_elements(v_resumen->'operaciones') AS x(value)
    ORDER BY (x.value->>'id_venta')::bigint
  LOOP
    v_venta := (v_operacion->>'id_venta')::bigint;
    v_fin := v_operacion->'financiamiento';
    v_plan := (v_fin->>'idPlanPago')::bigint;
    v_plan_estado := NULL;
    v_reserva_confirmada := NULL;

    -- Mantener historial de un plan completado sin hacerlo elegible para nuevos cobros.
    -- Solo la última versión, de una venta propia formalizada con contrato firmado.
    IF v_plan IS NULL AND v_operacion->>'modalidad'<>'CONTADO'
      AND v_operacion->>'estado_venta' IN ('CONTRATADA','COMPLETADA','CONFIRMADA') THEN
      SELECT pp.id_plan_pago,jsonb_build_object(
        'idPlanPago',pp.id_plan_pago,'codigoPlan',pp.codigo,'numeroCuotas',pp.numero_cuotas,
        'cuotasPagadas',coalesce(cu.pagadas,0),'montoVenta',pp.monto_venta,
        'inicialAdicionalPactada',pp.monto_inicial,'reservaAcreditada',pp.monto_reserva_aplicada,
        'capitalFinanciado',pp.capital_financiado,'interesTotalPactado',pp.monto_interes_total,
        'tasaInteresMensualPct',pp.tasa_interes_pct,'totalCuotasPactado',pp.monto_total_financiado,
        'saldoInicial',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0)),
        'saldoCuotas',coalesce(cu.saldo,0),'totalAplicadoCuotas',coalesce(cu.aplicado,0),
        'saldoTotal',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0))+coalesce(cu.saldo,0),
        'proximaCuota',NULL)
      INTO v_plan,v_fin
      FROM public.pag_planes_pago pp
      JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
      LEFT JOIN LATERAL (
        SELECT count(*) FILTER(WHERE z.saldo=0)::integer pagadas,coalesce(sum(z.saldo),0) saldo,
          coalesce(sum(z.monto_cuota-z.saldo),0) aplicado
        FROM (SELECT q.monto_cuota,public.fn_fin_saldo_cuota_confirmado_v1(q.id_cuota) saldo
          FROM public.pag_cuotas q JOIN public.cfg_estados_cuota eq USING(id_estado_cuota)
          WHERE q.id_plan_pago=pp.id_plan_pago AND eq.codigo<>'SUSTITUIDA') z
      ) cu ON true
      LEFT JOIN LATERAL (
        SELECT sum(a.monto_aplicado) aplicado FROM public.pag_aplicaciones_pago a
        JOIN public.cfg_tipos_aplicacion_pago ta ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND ta.codigo='INICIAL'
        JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
        JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago AND e.codigo='CONFIRMADO'
        WHERE (a.id_plan_pago=pp.id_plan_pago OR (pp.capital_apertura_prepago IS NOT NULL AND p.id_venta=v_venta
          AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v_venta)))
          AND a.id_cuota IS NULL AND a.activo
      ) ini ON true
      WHERE pp.id_venta=v_venta AND ep.codigo='COMPLETADO'
        AND (pp.es_vigente OR (NOT EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_venta=v_venta AND h.es_vigente)
          AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x
          WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)))
        AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
          WHERE ct.id_venta=v_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE');
    END IF;
    v_cuotas := '[]'::jsonb;
    v_movimientos := '[]'::jsonb;
    v_estados := jsonb_build_object(
      'cantidad',0,'pendientes',0,'parciales',0,'vencidas',0,
      'pagadas',0,'anuladas',0,'atrasadas',0,'proximas7Dias',0,
      'montoAtrasado',0,'montoProximo',0,'discrepanciasRegistro',0
    );

    IF v_plan IS NOT NULL THEN
      -- Defensa adicional: jamás utilizar un plan desvinculado de la venta
      -- previamente autorizada por el procedimiento privado del Portal.
      IF NOT EXISTS (
        SELECT 1 FROM public.pag_planes_pago pp
        JOIN public.cfg_estados_plan_pago ep
          ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
          AND ep.codigo IN ('ACTIVO','COMPLETADO')
        WHERE pp.id_plan_pago=v_plan AND pp.id_venta=v_venta
          AND ( (ep.codigo='ACTIVO' AND pp.es_vigente) OR (ep.codigo='COMPLETADO' AND (pp.es_vigente OR (NOT EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_venta=v_venta AND h.es_vigente) AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)))) )
          AND EXISTS (
            SELECT 1 FROM public.ven_contratos ct
            JOIN public.cfg_estados_contrato ec
              ON ec.id_estado_contrato=ct.id_estado_contrato
              AND ec.codigo='VIGENTE'
            WHERE ct.id_venta=v_venta AND ct.fecha_firma IS NOT NULL
          )
      ) THEN
        RAISE EXCEPTION 'PORTAL_PLAN_NO_AUTORIZADO|Plan inconsistente.';
      END IF;

      SELECT ep.codigo,least(pp.monto_reserva_aplicada,greatest(0,
        CASE WHEN v.id_reserva IS NULL THEN 0 ELSE public.fn_sep_credito_venta_confirmado_v1(v.id_venta,v.id_reserva) END))
      INTO v_plan_estado,v_reserva_confirmada
      FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
      JOIN public.ven_ventas v USING(id_venta) WHERE pp.id_plan_pago=v_plan AND v.id_venta=v_venta;

      WITH cuotas_base AS (
        SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,
          c.monto_capital,c.monto_interes,c.monto_cuota,
          ec.codigo AS estado_registrado,
          public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) AS saldo
        FROM public.pag_cuotas c
        JOIN public.cfg_estados_cuota ec
          ON ec.id_estado_cuota=c.id_estado_cuota
        WHERE c.id_plan_pago=v_plan
      ),
      clasificadas AS (
        SELECT b.*,
          public.fn_crm_clasificar_cuota_v1(
            b.estado_registrado,b.monto_cuota,
            b.monto_cuota-b.saldo,b.fecha_vencimiento,v_fecha_corte
          ) AS estado
        FROM cuotas_base b
      ), revision AS (
        SELECT c.*,coalesce(rv.monto,0) monto_revision,coalesce(rv.a_tiempo,0)>=c.saldo AND c.saldo>0 AS protegido
        FROM clasificadas c LEFT JOIN LATERAL (SELECT max(d.monto) monto,max(d.monto) FILTER(WHERE d.fecha_recepcion<=c.fecha_vencimiento AND d.fecha_operacion<=c.fecha_vencimiento) a_tiempo FROM sgi_finanzas_privado.fn_fin_cuotas_revision_v1(v_plan) d WHERE d.id_cuota=c.id_cuota) rv ON true
      )
      SELECT
        coalesce(jsonb_agg(jsonb_build_object(
          'idCuota',c.id_cuota,'numero',c.numero_cuota,
          'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
          'capital',c.monto_capital,'interes',c.monto_interes,
          'montoCuota',c.monto_cuota,
          'abonadoConfirmado',c.monto_cuota-c.saldo,
          'saldoCuota',(c.estado->>'saldoCuota')::numeric,
          'estadoCalculado',c.estado->>'estadoCalculado',
          'enRevision',c.saldo>0 AND c.monto_revision>0 AND c.estado->>'estadoCalculado' NOT IN ('ANULADA','SUSTITUIDA'),
          'montoEnRevision',least(greatest(c.saldo,0),c.monto_revision),
          'revisionATiempo',c.protegido,
          'estadoRegistrado',c.estado->>'estadoRegistrado',
          'estadoDifiereRegistro',(c.estado->>'estadoDifiereRegistro')::boolean,
          'cuotaAtrasada',((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido),
          'diasMora',CASE WHEN c.protegido THEN 0 ELSE (c.estado->>'diasMora')::integer END,
          'proxima7Dias',((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido)
        ) ORDER BY c.numero_cuota,c.id_cuota),'[]'::jsonb),
        jsonb_build_object(
          'cantidad',count(*)::integer,
          'enRevision',count(*) FILTER(WHERE c.saldo>0 AND c.monto_revision>0 AND c.estado->>'estadoCalculado' NOT IN ('ANULADA','SUSTITUIDA'))::integer,
          'pendientes',count(*) FILTER (WHERE c.estado->>'estado'='PENDIENTE')::integer,
          'parciales',count(*) FILTER (WHERE c.estado->>'estado'='PARCIAL')::integer,
          'vencidas',count(*) FILTER (WHERE c.estado->>'estado'='VENCIDA')::integer,
          'pagadas',count(*) FILTER (WHERE c.estado->>'estado'='PAGADA')::integer,
          'anuladas',count(*) FILTER (WHERE c.estado->>'estado'='ANULADA')::integer,
          'atrasadas',count(*) FILTER (WHERE ((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido))::integer,
          'proximas7Dias',count(*) FILTER (WHERE ((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido))::integer,
          'montoAtrasado',coalesce(sum(c.saldo) FILTER (
            WHERE ((c.estado->>'cuotaAtrasada')::boolean AND NOT c.protegido)),0),
          'montoProximo',coalesce(sum(c.saldo) FILTER (
            WHERE ((c.estado->>'proxima7Dias')::boolean AND NOT c.protegido)),0),
          'discrepanciasRegistro',count(*) FILTER (
            WHERE (c.estado->>'estadoDifiereRegistro')::boolean)::integer
        )
      INTO v_cuotas,v_estados
      FROM revision c;

      -- Movimientos: únicamente la porción de pagos CONFIRMADOS que fue
      -- efectivamente aplicada; no el importe completo del voucher.
      -- No se devuelven rutas de Storage, hash ni archivos internos.
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'idAplicacion',a.id_aplicacion_pago,
        'codigoPago',sgi_finanzas_privado.fn_codigo_fin_v1('PAG',CASE ta.codigo WHEN 'INICIAL' THEN 'INI' WHEN 'CUOTA' THEN 'CUO' ELSE 'OTR' END,p.id_pago,p.fecha_creacion),
        'tipo',ta.codigo,
        'numeroCuota',c.numero_cuota,
        'fechaOperacion',to_char(p.fecha_operacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
        'fechaAplicacion',to_char(a.fecha_aplicacion AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
        'montoAplicado',a.monto_aplicado
      ) ORDER BY a.fecha_aplicacion DESC,a.id_aplicacion_pago DESC),'[]'::jsonb)
      INTO v_movimientos
      FROM public.pag_aplicaciones_pago a
      JOIN public.pag_pagos p
        ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
        AND (p.id_venta=v_venta OR p.id_venta IS NULL)
      JOIN public.cfg_estados_pago ep
        ON ep.id_estado_pago=p.id_estado_pago AND ep.codigo='CONFIRMADO'
      JOIN public.cfg_tipos_aplicacion_pago ta
        ON ta.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
        AND ta.codigo IN ('CUOTA','INICIAL','AMORTIZACION_CAPITAL','INTERES_DEVENGADO')
      LEFT JOIN public.pag_cuotas c
        ON c.id_cuota=a.id_cuota AND c.id_plan_pago=a.id_plan_pago
      WHERE (a.id_plan_pago=v_plan OR (p.id_venta=v_venta
          AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v_venta)
          AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex
             WHERE ex.id_plan_nuevo=v_plan OR ex.id_plan_anterior=v_plan)))
        AND a.activo
        AND ((ta.codigo IN ('INICIAL','AMORTIZACION_CAPITAL','INTERES_DEVENGADO') AND a.id_cuota IS NULL)
          OR (ta.codigo='CUOTA' AND c.id_cuota IS NOT NULL));
      IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex
          WHERE ex.id_plan_nuevo=v_plan OR ex.id_plan_anterior=v_plan) THEN
        v_fin:=v_fin||jsonb_build_object('prepago',sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(v_venta)-'cuotas');
      END IF;
    END IF;

    v_items := v_items || jsonb_build_array(jsonb_build_object(
      'idVenta',v_venta,
      'codigoVenta',v_operacion->>'codigo_venta',
      'proyecto',v_operacion->>'proyecto',
      'manzana',v_operacion->>'manzana',
      'numeroLote',v_operacion->>'numero_lote',
      'modalidad',v_operacion->>'modalidad',
      'estadoVenta',v_operacion->>'estado_venta',
      'precioVenta',v_operacion->'precio_venta',
      'montoContadoAcreditado',v_operacion->'monto_contado_acreditado',
      'pagoContadoCompleto',v_operacion->'pago_contado_completo',
      'estadoPlan',v_plan_estado,
      'reservaConfirmada',v_reserva_confirmada,
      'financiamiento',v_fin,
      'cuotas',v_cuotas,
      'resumenEstados',v_estados,
      'movimientosConfirmados',v_movimientos
    ));
  END LOOP;

  RETURN jsonb_build_object(
    'items',v_items,'total',jsonb_array_length(v_items),
    'moneda','PEN','fechaCorte',to_char(v_fecha_corte,'YYYY-MM-DD'),
    'fuente','APLICACIONES_CONFIRMADAS',
    'advertenciaInicial','El saldo de inicial adicional sin aplicación confirmada es un importe por conciliar, no una mora automática.',
    'advertenciaPagos','Los vouchers pendientes, rechazados o pagos no aplicados no reducen los saldos.'
  );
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
    'idVoucher',v.id_voucher,'codigoVoucher',sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUO' WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INI' WHEN p.id_reserva IS NOT NULL THEN 'SEP' ELSE 'OTR' END,v.id_voucher,v.fecha_creacion),
    'idVenta',p.id_venta,'codigoVenta',venta.codigo,
    'destino',c.destino,'numeroCuota',q.numero_cuota,'idCuota',q.id_cuota,'idPlan',p.id_plan_pago,
    'estadoPrepago',CASE WHEN c.destino='PREPAGO' THEN (SELECT a.estado FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 x USING(id_solicitud) WHERE x.id_pago=p.id_pago) END,
    'monto',p.monto,'metodoPago',mp.nombre,'cuentaDeclarada',(SELECT c.nombre FROM public.fin_cuentas_financieras c WHERE c.id_cuenta_financiera=p.id_cuenta_declarada),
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
    'cuentas',CASE WHEN EXISTS(SELECT 1 FROM jsonb_array_elements(v_operaciones) o WHERE (o->>'planActivo')::boolean) THEN sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1() ELSE '[]'::jsonb END,
    'comprobantes',v_comprobantes,'total',jsonb_array_length(v_comprobantes),
    'moneda','PEN',
    'advertencia','Registrar un voucher no acredita ni descuenta una cuota. Finanzas revisa el archivo y solo las aplicaciones confirmadas reducen el saldo.'
  );
END;
$function$;
-- No modificar preferencias del contacto. Estos dos servicios únicamente emiten avisos de operaciones propias.
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_reservar_correo_pago_v1()
 RETURNS TABLE(id_aviso bigint, intento integer, evento text, destinatario text, nombre text, referencia text, codigo_pago text, proyecto text, lote text, concepto text, monto numeric, moneda text, fecha_operacion date, fecha_evento timestamp with time zone, motivo text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET estado='AGOTADO',finalizado_en=now(),ultimo_error='LIMITE_INTENTOS' WHERE a.estado='PENDIENTE' AND a.intentos>=6 AND a.intentar_en<=now();
 RETURN QUERY WITH candidato AS (
  SELECT a.id_aviso FROM sgi_finanzas_privado.avisos_correo_pago_v1 a
  WHERE a.estado='PENDIENTE' AND a.intentos<6 AND a.intentar_en<=now()
  -- Conserva el orden recibido antes de confirmado si ambos están listos.
  ORDER BY a.id_aviso LIMIT 1 FOR UPDATE SKIP LOCKED
 ), reservado AS (
  UPDATE sgi_finanzas_privado.avisos_correo_pago_v1 a SET intentos=a.intentos+1,intentar_en=now()+interval '15 minutes'
  FROM candidato c WHERE a.id_aviso=c.id_aviso RETURNING a.*
 )
 SELECT a.id_aviso,a.intentos,a.evento,contacto.valor::text,concat_ws(' ',pe.nombres,pe.apellido_paterno)::text,
 a.referencia,a.codigo_pago,a.proyecto,a.lote,a.concepto,a.monto,a.moneda,a.fecha_operacion,a.fecha_evento,a.motivo
 FROM reservado a LEFT JOIN public.core_personas pe ON pe.id_persona=a.id_persona AND pe.activo
 LEFT JOIN LATERAL (
  SELECT c.valor FROM public.core_personas_contactos c JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
  WHERE pe.id_persona IS NOT NULL AND c.id_persona=a.id_persona AND t.codigo='EMAIL' AND t.activo AND c.principal AND c.verificado AND c.activo
  AND ((a.id_reserva IS NOT NULL AND EXISTS(SELECT 1 FROM public.ven_reservas re WHERE re.id_reserva=a.id_reserva AND re.id_persona=a.id_persona))
    OR (a.id_reserva IS NULL AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=a.id_venta AND cl.id_persona=a.id_persona AND cl.activo)))
  AND EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE p.id_pago=a.id_pago
   AND p.monto=a.monto AND (a.evento='RECIBIDO' OR (a.evento='CONFIRMADO' AND ep.codigo='CONFIRMADO') OR (a.evento='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL)))
  ORDER BY c.id_persona_contacto DESC LIMIT 1
 ) contacto ON true;
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_reservar_correo_rechazo_v1()
 RETURNS TABLE(id_voucher bigint, intento integer, destinatario text, nombre text, codigo_venta text, proyecto text, lote text, concepto text, monto numeric, moneda text, fecha_operacion date, motivo text, ruta text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 UPDATE sgi_finanzas_privado.avisos_correo_rechazo_v1 a SET estado='AGOTADO',finalizado_en=now(),ultimo_error='LIMITE_INTENTOS'
 WHERE a.estado='PENDIENTE' AND a.intentos>=6 AND a.intentar_en<=now();
 RETURN QUERY
 WITH candidato AS (
 SELECT a.id_voucher FROM sgi_finanzas_privado.avisos_correo_rechazo_v1 a
 WHERE a.estado='PENDIENTE' AND a.intentos<6 AND a.intentar_en<=now()
 ORDER BY a.intentar_en,a.id_voucher LIMIT 1 FOR UPDATE SKIP LOCKED
 ), reservado AS (
 UPDATE sgi_finanzas_privado.avisos_correo_rechazo_v1 a SET intentos=a.intentos+1,intentar_en=now()+interval '15 minutes'
 FROM candidato c WHERE a.id_voucher=c.id_voucher RETURNING a.*
 )
 SELECT a.id_voucher,a.intentos,contacto.valor::text,concat_ws(' ',pe.nombres,pe.apellido_paterno)::text,
 a.codigo_venta,a.proyecto,a.lote,a.concepto,a.monto,a.moneda,a.fecha_operacion,a.motivo,a.ruta
 FROM reservado a LEFT JOIN public.core_personas pe ON pe.id_persona=a.id_persona AND pe.activo
 LEFT JOIN LATERAL (
 SELECT c.valor FROM public.core_personas_contactos c JOIN public.cfg_tipos_contacto t USING(id_tipo_contacto)
 WHERE pe.id_persona IS NOT NULL AND c.id_persona=a.id_persona AND t.codigo='EMAIL' AND t.activo AND c.principal AND c.verificado AND c.activo
 AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) WHERE vc.id_venta=a.id_venta AND cl.id_persona=a.id_persona AND cl.activo)
 AND EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher ev USING(id_estado_voucher) JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE v.id_voucher=a.id_voucher AND v.activo AND ev.codigo='RECHAZADO' AND ep.codigo='ANULADO' AND p.fecha_confirmacion IS NULL)
 ORDER BY c.id_persona_contacto DESC LIMIT 1
 ) contacto ON true;
END;
$function$;
COMMIT;
