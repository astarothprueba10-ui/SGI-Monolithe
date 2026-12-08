-- 244: lecturas de portal versionadas y avisos de atencion. Sin escrituras financieras.
BEGIN;
CREATE OR REPLACE FUNCTION public.sp_portal_cliente_resumen_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_persona bigint; v_nombre text; v_items jsonb;
BEGIN
 SELECT u.id_persona, concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)
 INTO v_persona,v_nombre
 FROM public.seg_usuarios u
 JOIN public.core_personas per ON per.id_persona=u.id_persona AND per.activo
 JOIN public.cfg_estados_usuario eu ON eu.id_estado_usuario=u.id_estado_usuario
  AND eu.activo AND eu.permite_acceso
 WHERE u.id_usuario=p_actor AND p_actor>0
   AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
   AND EXISTS(
     SELECT 1 FROM public.seg_usuarios_roles ur
     JOIN public.seg_roles rr ON rr.id_rol=ur.id_rol AND rr.codigo='CLIENTE'
       AND rr.activo
     WHERE ur.id_usuario=u.id_usuario AND ur.activo
   );
 IF v_persona IS NULL THEN
   RAISE EXCEPTION 'PORTAL_ACCESO_DENEGADO|Identidad cliente no autorizada.';
 END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(t)||CASE WHEN t.financiamiento IS NULL AND t.modalidad<>'CONTADO'
 AND t.estado_venta IN ('CONTRATADA','CONFIRMADA','COMPLETADA')
 AND EXISTS(SELECT 1 FROM public.pag_planes_pago p JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
  WHERE p.id_venta=t.id_venta AND p.es_vigente AND ep.codigo='COMPLETADO'
  AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex WHERE ex.id_plan_anterior=p.id_plan_pago OR ex.id_plan_nuevo=p.id_plan_pago)
  AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
    WHERE ct.id_venta=t.id_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE'))
 THEN jsonb_build_object('prepago',sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(t.id_venta)-'cuotas') ELSE '{}'::jsonb END ORDER BY t.id_venta),'[]'::jsonb)
 INTO v_items
 FROM (
  SELECT v.id_venta,v.codigo AS codigo_venta,
   ev.codigo AS estado_venta,
   pro.nombre AS proyecto,pro.distrito,pro.provincia,pro.departamento,
   l.numero AS numero_lote,l.codigo AS codigo_lote,l.area_m2,
   m.codigo AS manzana,e.nombre AS etapa,
   v.precio_venta,
   mv.codigo AS modalidad,
   CASE WHEN mv.codigo='CONTADO' THEN coalesce(co.acreditado,0) ELSE NULL END AS monto_contado_acreditado,
   CASE WHEN mv.codigo='CONTADO' AND ev.codigo IN ('CONFIRMADA','CONTRATADA','COMPLETADA')
     AND v.precio_venta>0 AND coalesce(co.acreditado,0)>=v.precio_venta
     AND NOT EXISTS (SELECT 1 FROM public.ven_ventas_medios_pago mp
       WHERE mp.id_venta=v.id_venta AND mp.estado_revision='PENDIENTE')
   THEN true ELSE false END AS pago_contado_completo,
   CASE WHEN pp.id_plan_pago IS NULL THEN NULL
     ELSE jsonb_build_object(
       'idPlanPago',pp.id_plan_pago,
       'codigoPlan',pp.codigo,
       'numeroCuotas',pp.numero_cuotas,
       'cuotasPagadas',coalesce(cu.cuotas_pagadas,0),
       'montoVenta',pp.monto_venta,
       'inicialAdicionalPactada',pp.monto_inicial,
       'reservaAcreditada',pp.monto_reserva_aplicada,
       'capitalFinanciado',pp.capital_financiado,
       'interesTotalPactado',pp.monto_interes_total,
       'tasaInteresMensualPct',pp.tasa_interes_pct,
       'totalCuotasPactado',pp.monto_total_financiado,
       'saldoInicial',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0)),
       'saldoCuotas',coalesce(cu.saldo_cuotas,0),
       'totalAplicadoCuotas',coalesce(cu.aplicado_cuotas,0),
       'saldoTotal',greatest(0,pp.monto_inicial-coalesce(ini.aplicado,0))
          + coalesce(cu.saldo_cuotas,0),
       'proximaCuota',CASE WHEN prox.id_cuota IS NULL THEN NULL
           ELSE jsonb_build_object(
            'idCuota',prox.id_cuota,'numero',prox.numero_cuota,
            'fechaVencimiento',to_char(prox.fecha_vencimiento,'YYYY-MM-DD'),
            'monto',prox.monto_cuota,'saldo',prox.saldo,
            'estado',CASE WHEN prox.fecha_vencimiento<
                       (now() AT TIME ZONE 'America/Lima')::date THEN 'VENCIDA'
                         WHEN prox.saldo<prox.monto_cuota THEN 'PARCIAL'
                         ELSE 'PENDIENTE' END)
         END
     )||CASE WHEN pp.capital_apertura_prepago IS NOT NULL OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex WHERE ex.id_plan_anterior=pp.id_plan_pago OR ex.id_plan_nuevo=pp.id_plan_pago) THEN jsonb_build_object('prepago',
       sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(v.id_venta)-'cuotas') ELSE '{}'::jsonb END END AS financiamiento
  FROM public.crm_clientes cl
  JOIN public.ven_ventas_clientes vc ON vc.id_cliente=cl.id_cliente
  JOIN public.ven_ventas v ON v.id_venta=vc.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.inm_proyectos pro ON pro.id_proyecto=l.id_proyecto
  LEFT JOIN public.inm_manzanas m ON m.id_manzana=l.id_manzana
  LEFT JOIN public.inm_etapas e ON e.id_etapa=m.id_etapa
  LEFT JOIN LATERAL (
    SELECT coalesce(sum(pg.monto),0)
      + CASE WHEN v.id_reserva IS NOT NULL
         THEN coalesce(public.fn_sep_credito_venta_confirmado_v1(v.id_venta,v.id_reserva),0)
         ELSE 0 END AS acreditado
    FROM public.pag_pagos pg
    JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago AND ep.codigo='CONFIRMADO'
    WHERE pg.id_venta=v.id_venta AND pg.id_reserva IS NULL AND pg.id_moneda=v.id_moneda
      AND EXISTS (SELECT 1 FROM public.fin_movimientos fm
        JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
        JOIN public.fin_categorias fc ON fc.id_categoria=fm.id_categoria
        WHERE fm.id_pago=pg.id_pago AND em.codigo='CONFIRMADO'
          AND fc.codigo='INGRESO_VENTA_LOTE' AND fm.monto=pg.monto)
  ) co ON mv.codigo='CONTADO'
  LEFT JOIN LATERAL (
    SELECT p.* FROM public.pag_planes_pago p
    JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=p.id_estado_plan_pago
      AND ep.codigo='ACTIVO'
    WHERE p.id_venta=v.id_venta AND p.es_vigente
      AND EXISTS (
       SELECT 1 FROM public.ven_contratos ct
       JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
         AND ec.codigo='VIGENTE'
       WHERE ct.id_venta=v.id_venta AND ct.fecha_firma IS NOT NULL
      )
    ORDER BY p.numero_version DESC,p.id_plan_pago DESC LIMIT 1
  ) pp ON true
  LEFT JOIN LATERAL (
    SELECT count(*) FILTER(WHERE z.saldo=0)::integer AS cuotas_pagadas,
       coalesce(sum(z.saldo),0) AS saldo_cuotas,
       coalesce(sum(greatest(0,z.monto_cuota-z.saldo)),0) AS aplicado_cuotas
    FROM (
      SELECT c.monto_cuota,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo
      FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
      WHERE c.id_plan_pago=pp.id_plan_pago AND ec.codigo<>'SUSTITUIDA'
    ) z
  ) cu ON pp.id_plan_pago IS NOT NULL
  LEFT JOIN LATERAL (
    SELECT coalesce(sum(a.monto_aplicado),0) aplicado
    FROM public.pag_aplicaciones_pago a
    JOIN public.cfg_tipos_aplicacion_pago tp
      ON tp.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND tp.codigo='INICIAL'
    JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=a.id_plan_pago
    JOIN public.cfg_estados_pago st ON st.id_estado_pago=p.id_estado_pago
      AND st.codigo='CONFIRMADO'
    WHERE (a.id_plan_pago=pp.id_plan_pago OR (pp.capital_apertura_prepago IS NOT NULL AND p.id_venta=v.id_venta
       AND EXISTS(SELECT 1 FROM public.pag_planes_pago h WHERE h.id_plan_pago=a.id_plan_pago AND h.id_venta=v.id_venta)))
      AND a.id_cuota IS NULL AND a.activo
  ) ini ON pp.id_plan_pago IS NOT NULL
  LEFT JOIN LATERAL (
    SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,c.monto_cuota,
       public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) AS saldo
    FROM public.pag_cuotas c
    JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
    WHERE c.id_plan_pago=pp.id_plan_pago AND ec.codigo NOT IN ('ANULADA','SUSTITUIDA')
      AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
    ORDER BY c.fecha_vencimiento,c.numero_cuota,c.id_cuota LIMIT 1
  ) prox ON pp.id_plan_pago IS NOT NULL
  WHERE cl.id_persona=v_persona AND cl.activo
 ) t;
 RETURN jsonb_build_object(
   'cliente',jsonb_build_object('nombreMostrar',v_nombre),
   'operaciones',v_items,
   'fechaConsulta',to_char(now() AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
   'moneda','PEN');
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
          'estadoRegistrado',c.estado->>'estadoRegistrado',
          'estadoDifiereRegistro',(c.estado->>'estadoDifiereRegistro')::boolean,
          'cuotaAtrasada',(c.estado->>'cuotaAtrasada')::boolean,
          'diasMora',(c.estado->>'diasMora')::integer,
          'proxima7Dias',(c.estado->>'proxima7Dias')::boolean
        ) ORDER BY c.numero_cuota,c.id_cuota),'[]'::jsonb),
        jsonb_build_object(
          'cantidad',count(*)::integer,
          'pendientes',count(*) FILTER (WHERE c.estado->>'estado'='PENDIENTE')::integer,
          'parciales',count(*) FILTER (WHERE c.estado->>'estado'='PARCIAL')::integer,
          'vencidas',count(*) FILTER (WHERE c.estado->>'estado'='VENCIDA')::integer,
          'pagadas',count(*) FILTER (WHERE c.estado->>'estado'='PAGADA')::integer,
          'anuladas',count(*) FILTER (WHERE c.estado->>'estado'='ANULADA')::integer,
          'atrasadas',count(*) FILTER (WHERE (c.estado->>'cuotaAtrasada')::boolean)::integer,
          'proximas7Dias',count(*) FILTER (WHERE (c.estado->>'proxima7Dias')::boolean)::integer,
          'montoAtrasado',coalesce(sum(c.saldo) FILTER (
            WHERE (c.estado->>'cuotaAtrasada')::boolean),0),
          'montoProximo',coalesce(sum(c.saldo) FILTER (
            WHERE (c.estado->>'proxima7Dias')::boolean),0),
          'discrepanciasRegistro',count(*) FILTER (
            WHERE (c.estado->>'estadoDifiereRegistro')::boolean)::integer
        )
      INTO v_cuotas,v_estados
      FROM clasificadas c;

      -- Movimientos: únicamente la porción de pagos CONFIRMADOS que fue
      -- efectivamente aplicada; no el importe completo del voucher.
      -- No se devuelven rutas de Storage, hash ni archivos internos.
      SELECT coalesce(jsonb_agg(jsonb_build_object(
        'idAplicacion',a.id_aplicacion_pago,
        'codigoPago',p.codigo,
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
        'saldo',public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)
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
  AND ((v.value->>'estadoVoucher')='PENDIENTE' OR EXISTS (
   SELECT 1 FROM jsonb_array_elements(v_vouchers->'operaciones') op(value)
   WHERE op.value->>'idVenta'=v.value->>'idVenta' AND (op.value->>'planActivo')::boolean
     AND op.value->>'idPlan'=v.value->>'idPlan'
     AND ((v.value->>'destino'='INICIAL' AND (op.value->>'saldoInicial')::numeric>0)
     OR (v.value->>'destino'='CUOTA' AND EXISTS(SELECT 1 FROM jsonb_array_elements(op.value->'cuotas') c(value)
           WHERE c.value->>'idCuota'=v.value->>'idCuota' AND (c.value->>'saldo')::numeric>0)))
  ))
  UNION ALL
  SELECT 'ATENCION_PREPAGO:'||a.id_solicitud::text||':'||a.version_revision::text,
    'ATENCION_PREPAGO',CASE WHEN a.estado='REQUIERE_INFORMACION' THEN 'atencion' ELSE 'info' END,
    CASE a.estado WHEN 'RECIBIDA' THEN 'Solicitud de amortización recibida' WHEN 'EN_REVISION' THEN 'Amortización en revisión'
      WHEN 'REQUIERE_INFORMACION' THEN 'Finanzas solicita información' WHEN 'ATENDIDA' THEN 'Atención de amortización finalizada' ELSE 'Atención de amortización cancelada' END,
    'Compra '||v.codigo||': '||coalesce(nullif(btrim(a.mensaje_finanzas),''),'Consulta el estado de tu solicitud.')||' No constituye confirmación de pago.',
    '/portal/cronograma?venta='||a.id_venta::text,'Ver atención',CASE WHEN a.estado='REQUIERE_INFORMACION' THEN 2 ELSE 4 END,
    to_char(a.actualizado_en AT TIME ZONE 'America/Lima','YYYY-MM-DD')
  FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 a JOIN public.ven_ventas v USING(id_venta)
  WHERE a.id_actor=p_actor AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_crono->'items') o(value) WHERE o.value->>'idVenta'=a.id_venta::text)
    AND (a.estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION') OR a.actualizado_en>=now()-interval '30 days')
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
COMMIT;
