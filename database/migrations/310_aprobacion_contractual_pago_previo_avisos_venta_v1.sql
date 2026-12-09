-- 310: reconciliar flujo de pago previo con aprobación contractual y aviso de venta nueva.
-- No altera ventas ni pagos existentes. Mantiene los controles de conciliación, firma, documentos y cronograma.
BEGIN;
CREATE OR REPLACE FUNCTION public.sp_crm_aprobar_firma_contrato_v8(p_actor bigint, p_contrato bigint, p_archivo bigint, p_fecha_firma date, p_firma_revisada boolean, p_observaciones character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_lote bigint;
  v_venta bigint;
  v_prospecto bigint;
  v_estado_lote varchar;
  v_estado_venta varchar;
  v_estado_contrato varchar;
  v_modalidad varchar;
  v_codigo_venta varchar;
  v_codigo_contrato varchar;
  v_precio_venta numeric;
  v_fecha_emision date;
  v_fecha_venta date;
  v_id_estado_lote_actual integer;
  v_id_estado_lote_vendido integer;
  v_id_estado_venta_contratada integer;
  v_id_estado_contrato_vigente integer;
  v_id_estado_prospecto_convertido integer;
  v_id_estado_plan_activo integer;
  v_id_estado_cuota_pendiente integer;
  v_id_tipo_seguimiento integer;
  v_clave_archivo varchar;
  v_mime_archivo varchar;
  v_tamano_archivo bigint;
  v_storage_id uuid;
  v_mime_storage varchar;
  v_tamano_storage bigint;
  v_plan bigint;
  v_id_politica bigint;
  v_es_politica_versionada boolean;
  v_estado_plan varchar;
  v_num_cuotas integer;
  v_capital numeric;
  v_monto_plan numeric;
  v_inicial numeric;
  v_cuota_base numeric;
  v_tasa_mensual numeric;
  v_tasa_aplicada numeric;
  v_es_frances boolean;
  v_programado jsonb;
  v_fila_programada jsonb;
  v_precio_base numeric;
  v_inicial_adicional numeric;
  v_reserva_base numeric;
  v_frances_v2 boolean;
  v_cuota_francesa numeric;
  v_saldo_restante numeric;
  v_interes_cuota numeric;
  v_interes_acumulado numeric;
  v_interes_previsto numeric;
  v_importe_cuota numeric;
  v_primer_vencimiento date;
  v_cuotas_creadas integer := 0;
  v_aprobacion bigint;
  v_pago_separacion jsonb;
  v_i integer;
BEGIN
  IF p_actor IS NULL OR p_actor <= 0
     OR p_contrato IS NULL OR p_contrato <= 0
     OR p_archivo IS NULL OR p_archivo <= 0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Identificadores obligatorios invalidos.';
  END IF;

  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.approve'),false) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere sales.approve.';
  END IF;

  IF p_firma_revisada IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La revision manual de firma debe estar confirmada.';
  END IF;

  IF p_fecha_firma IS NULL OR p_fecha_firma > current_date THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|Fecha de firma invalida o futura.';
  END IF;

  IF p_observaciones IS NULL OR length(btrim(p_observaciones)) NOT BETWEEN 15 AND 500 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Indicar observaciones de revision de 15 a 500 caracteres.';
  END IF;

  -- Orden de bloqueo: lote -> venta y contrato -> evidencia -> plan.
  SELECT v.id_lote INTO v_lote
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  WHERE c.id_contrato=p_contrato;

  IF v_lote IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_EXISTE|El contrato no existe.';
  END IF;

  PERFORM 1 FROM public.inm_lotes WHERE id_lote=v_lote FOR UPDATE;

  SELECT v.id_venta,v.codigo,ev.codigo,c.codigo,ec.codigo,
         m.codigo,v.precio_venta,c.fecha_emision,v.fecha_venta::date,
         el.codigo,l.id_estado_lote
  INTO v_venta,v_codigo_venta,v_estado_venta,v_codigo_contrato,v_estado_contrato,
       v_modalidad,v_precio_venta,v_fecha_emision,v_fecha_venta,
       v_estado_lote,v_id_estado_lote_actual
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
  JOIN public.cfg_modalidades_venta m ON m.id_modalidad_venta=v.id_modalidad_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
  WHERE c.id_contrato=p_contrato AND v.id_lote=v_lote
  FOR UPDATE OF v,c;

  IF v_venta IS NULL
     OR v_estado_venta<>'PENDIENTE'
     OR v_estado_contrato<>'PENDIENTE_FIRMA'
     OR v_estado_lote<>'RESERVADO'
     OR v_codigo_venta NOT LIKE 'VTA-PND-%'
     OR v_codigo_contrato NOT LIKE 'CON-PND-%' THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Venta, contrato o lote no admiten la aprobacion.';
  END IF;

  PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_venta FOR UPDATE;
  IF NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_venta) THEN
    RAISE EXCEPTION 'PAGO_NO_CONCILIADO|La firma no puede aprobarse hasta completar la validación financiera.';
  END IF;
  IF p_fecha_firma < greatest(coalesce(v_fecha_emision,v_fecha_venta),v_fecha_venta) THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La firma no puede ser anterior a la venta o emision.';
  END IF;

  IF EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones WHERE id_contrato=p_contrato) THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|El contrato ya cuenta con aprobacion.';
  END IF;

  SELECT a.clave_archivo,a.tipo_mime,a.tamano_bytes
  INTO v_clave_archivo,v_mime_archivo,v_tamano_archivo
  FROM public.ven_contratos_archivos a
  WHERE a.id_contrato_archivo=p_archivo
    AND a.id_contrato=p_contrato
    AND a.vigente=true
  FOR UPDATE OF a;

  IF v_clave_archivo IS NULL OR v_clave_archivo !~
    ('^contratos/'||p_contrato::text||
     '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$') THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|PDF vigente no vinculado al contrato.';
  END IF;

  SELECT o.id, o.metadata->>'mimetype', (o.metadata->>'size')::bigint
  INTO v_storage_id,v_mime_storage,v_tamano_storage
  FROM storage.objects o
  WHERE o.bucket_id='contratos-firmados-private'
    AND o.name=v_clave_archivo;

  IF v_storage_id IS NULL
     OR v_mime_archivo IS DISTINCT FROM 'application/pdf'
     OR v_mime_storage IS DISTINCT FROM 'application/pdf'
     OR v_tamano_archivo IS NULL
     OR v_tamano_archivo <= 0
     OR v_tamano_archivo>10485760
     OR v_tamano_storage IS DISTINCT FROM v_tamano_archivo THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|Archivo PDF no disponible o alterado en Storage.';
  END IF;

  SELECT pr.id_prospecto INTO v_prospecto
  FROM public.ven_ventas_clientes vc
  JOIN public.crm_clientes cli ON cli.id_cliente=vc.id_cliente
  JOIN public.crm_prospectos pr ON pr.id_persona=cli.id_persona
  WHERE vc.id_venta=v_venta AND vc.titular AND cli.activo AND pr.activo
  LIMIT 1;

  IF v_prospecto IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|No existe prospecto titular activo.';
  END IF;

  SELECT id_estado_lote INTO v_id_estado_lote_vendido
  FROM public.cfg_estados_lote WHERE codigo='VENDIDO' AND activo=true;

  SELECT id_estado_venta INTO v_id_estado_venta_contratada
  FROM public.cfg_estados_venta WHERE codigo='CONTRATADA' AND activo=true;

  SELECT id_estado_contrato INTO v_id_estado_contrato_vigente
  FROM public.cfg_estados_contrato WHERE codigo='VIGENTE' AND activo=true;

  SELECT id_estado_prospecto INTO v_id_estado_prospecto_convertido
  FROM public.cfg_estados_prospecto WHERE codigo='CONVERTIDO' AND activo=true;

  IF v_id_estado_lote_vendido IS NULL OR v_id_estado_venta_contratada IS NULL
     OR v_id_estado_contrato_vigente IS NULL OR v_id_estado_prospecto_convertido IS NULL THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados necesarios.';
  END IF;

  IF v_modalidad='FINANCIADA' THEN
    SELECT p.id_plan_pago, ep.codigo,p.numero_cuotas,p.capital_financiado,
           p.monto_venta,p.monto_inicial+p.monto_reserva_aplicada,p.tasa_interes_pct,p.monto_interes_total
    INTO v_plan,v_estado_plan,v_num_cuotas,v_capital,v_monto_plan,v_inicial,v_tasa_mensual,v_interes_previsto
    FROM public.pag_planes_pago p
    JOIN public.cfg_estados_plan_pago ep
      ON ep.id_estado_plan_pago=p.id_estado_plan_pago
    WHERE p.id_venta=v_venta AND p.es_vigente=true
    FOR UPDATE OF p;

    IF v_plan IS NULL OR v_estado_plan<>'PENDIENTE'
       OR v_num_cuotas NOT BETWEEN 1 AND 36 OR v_capital<=0
       OR v_monto_plan<>v_precio_venta
       OR v_capital<>(v_monto_plan-v_inicial)
       OR EXISTS (SELECT 1 FROM public.pag_cuotas cu WHERE cu.id_plan_pago=v_plan)
       OR EXISTS (
         SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago)
         WHERE pg.id_venta=v_venta AND ep.codigo<>'ANULADO' AND (
           ep.codigo<>'CONFIRMADO' OR pg.id_reserva IS NOT NULL
           OR pg.id_plan_pago IS DISTINCT FROM v_plan
           OR NOT sgi_finanzas_privado.fn_fin_ingreso_real_v1(pg.id_pago)
           OR NOT public.fn_fin_voucher_privado_disponible_v1(pg.id_pago)
           OR NOT EXISTS (
             SELECT 1 FROM public.ven_ventas_comprobantes c
             WHERE c.id_venta=v_venta AND c.estado_revision='APROBADO'
               AND (EXISTS (SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 r
                      WHERE r.id_venta=v_venta AND r.id_comprobante=c.id_comprobante AND r.id_pago=pg.id_pago AND r.decision='APROBADO')
                 OR EXISTS (SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
                      WHERE d.id_venta=v_venta AND d.id_comprobante=c.id_comprobante AND d.id_pago=pg.id_pago AND d.estado='CONCILIADO'))
           )
           OR EXISTS (SELECT 1 FROM public.pag_aplicaciones_pago ap JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
                      WHERE ap.id_pago=pg.id_pago AND ap.activo
                      AND (ap.id_cuota IS NOT NULL OR ap.id_plan_pago IS DISTINCT FROM v_plan OR t.codigo IS DISTINCT FROM 'INICIAL'))
           OR (SELECT coalesce(sum(ap.monto_aplicado),0) FROM public.pag_aplicaciones_pago ap
               JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
               WHERE ap.id_pago=pg.id_pago AND ap.activo AND ap.id_plan_pago=v_plan AND t.codigo='INICIAL') IS DISTINCT FROM pg.monto
         )
       )
    THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Plan financiado no apto para activar.';
    END IF;

    SELECT id_estado_plan_pago INTO v_id_estado_plan_activo
    FROM public.cfg_estados_plan_pago
    WHERE codigo='ACTIVO' AND activo=true;

    SELECT id_estado_cuota INTO v_id_estado_cuota_pendiente
    FROM public.cfg_estados_cuota
    WHERE codigo='PENDIENTE' AND activo=true;

    IF v_id_estado_plan_activo IS NULL OR v_id_estado_cuota_pendiente IS NULL THEN
      RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados del plan/cuotas.';
    END IF;

  ELSIF v_modalidad='CONTADO' THEN
    IF EXISTS (SELECT 1 FROM public.pag_planes_pago p WHERE p.id_venta=v_venta AND p.es_vigente)
       OR EXISTS (
         SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago)
         WHERE pg.id_venta=v_venta AND ep.codigo<>'ANULADO' AND (
           ep.codigo<>'CONFIRMADO' OR pg.id_reserva IS NOT NULL
           OR pg.id_plan_pago IS NOT NULL
           OR NOT sgi_finanzas_privado.fn_fin_ingreso_real_v1(pg.id_pago)
           OR NOT public.fn_fin_voucher_privado_disponible_v1(pg.id_pago)
           OR NOT EXISTS (
             SELECT 1 FROM public.ven_ventas_comprobantes c
             WHERE c.id_venta=v_venta AND c.estado_revision='APROBADO'
               AND (EXISTS (SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 r
                      WHERE r.id_venta=v_venta AND r.id_comprobante=c.id_comprobante AND r.id_pago=pg.id_pago AND r.decision='APROBADO')
                 OR EXISTS (SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
                      WHERE d.id_venta=v_venta AND d.id_comprobante=c.id_comprobante AND d.id_pago=pg.id_pago AND d.estado='CONCILIADO'))
           )
           OR EXISTS (SELECT 1 FROM public.pag_aplicaciones_pago ap JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
                      WHERE ap.id_pago=pg.id_pago AND ap.activo
                      AND (ap.id_cuota IS NOT NULL OR ap.id_plan_pago IS NOT NULL OR t.codigo IS DISTINCT FROM 'VENTA_CONTADO'))
           
         )
       ) THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|La venta contado requiere revision financiera.';
    END IF;
  ELSE
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Modalidad de venta no admitida.';
  END IF;

  UPDATE public.ven_contratos
  SET id_estado_contrato=v_id_estado_contrato_vigente,
      fecha_firma=p_fecha_firma,
      fecha_inicio_vigencia=p_fecha_firma,
      observaciones=concat('Firma revisada; aprobacion usuario ',p_actor::text),
      fecha_actualizacion=now()
  WHERE id_contrato=p_contrato;

  UPDATE public.ven_ventas
  SET id_estado_venta=v_id_estado_venta_contratada,
      fecha_actualizacion=now()
  WHERE id_venta=v_venta;

  UPDATE public.inm_lotes
  SET id_estado_lote=v_id_estado_lote_vendido,
      fecha_actualizacion=now()
  WHERE id_lote=v_lote;

  INSERT INTO public.inm_lotes_historial_estado(
    id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario
  ) VALUES(
    v_lote,v_id_estado_lote_actual,v_id_estado_lote_vendido,
    left('Venta contratada '||v_codigo_venta,255),now(),p_actor
  );

  UPDATE public.crm_prospectos
  SET id_estado_prospecto=v_id_estado_prospecto_convertido,
      fecha_conversion=now(),fecha_actualizacion=now()
  WHERE id_prospecto=v_prospecto;

  IF v_modalidad='FINANCIADA' THEN
    v_primer_vencimiento:=(p_fecha_firma + interval '1 month')::date;

    UPDATE public.pag_planes_pago
    SET id_estado_plan_pago=v_id_estado_plan_activo,
        fecha_inicio=p_fecha_firma,
        fecha_primera_cuota=v_primer_vencimiento,
        descripcion_condiciones=CASE
          WHEN descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
            OR descripcion_condiciones LIKE 'FRANCES_POLITICA_V%'
            THEN descripcion_condiciones
          ELSE 'Plan activo desde firma contractual validada'
        END,
        fecha_actualizacion=now()
    WHERE id_plan_pago=v_plan;

    INSERT INTO public.pag_planes_pago_historial_estado(
      id_plan_pago,id_estado_anterior,id_estado_nuevo,
      fecha_cambio,motivo,id_usuario_cambio
    )
    SELECT v_plan,e.id_estado_plan_pago,v_id_estado_plan_activo,
           now(),'Activacion por aprobacion de contrato '||v_codigo_contrato,p_actor
    FROM public.cfg_estados_plan_pago e
    WHERE e.codigo='PENDIENTE' AND e.activo=true;


    IF EXISTS(
      SELECT 1 FROM public.pag_planes_pago
      WHERE id_plan_pago=v_plan AND (descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
        OR descripcion_condiciones LIKE 'FRANCES_POLITICA_V%')
    ) THEN
      SELECT monto_venta,monto_inicial,monto_reserva_aplicada,
             id_politica_financiera,descripcion_condiciones LIKE 'FRANCES_POLITICA_V%'
      INTO STRICT v_precio_base,v_inicial_adicional,v_reserva_base,
                  v_id_politica,v_es_politica_versionada
      FROM public.pag_planes_pago WHERE id_plan_pago=v_plan;
      IF v_es_politica_versionada THEN
        IF v_id_politica IS NULL THEN
          RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|Sin versión contractual congelada.';
        END IF;
        v_programado:=public.fn_fin_simular_frances_politica_v1(
          v_precio_base,v_reserva_base,v_inicial_adicional+v_reserva_base,
          v_num_cuotas,v_id_politica,p_fecha_firma);
        -- El simulador de políticas devuelve 'cuotas'; el generador legado devuelve 'items'.
        v_programado:=v_programado||jsonb_build_object('items',v_programado->'cuotas');
      ELSE
        v_programado:=public.fn_crm_generar_cronograma_frances_v2(
          v_precio_base,v_reserva_base,v_inicial_adicional,
          v_num_cuotas,p_fecha_firma);
      END IF;
      IF (v_programado->>'capitalFinanciado')::numeric IS DISTINCT FROM v_capital
         OR (v_programado->>'interesTotal')::numeric IS DISTINCT FROM COALESCE(v_interes_previsto,0)
         OR (v_programado->>'fechaPrimeraCuota')::date IS DISTINCT FROM v_primer_vencimiento
         OR jsonb_typeof(v_programado->'items') IS DISTINCT FROM 'array'
         OR jsonb_array_length(v_programado->'items') IS DISTINCT FROM v_num_cuotas
      THEN
        RAISE EXCEPTION 'PLAN_INCONSISTENTE|Cronograma definitivo distinto al plan firmado.';
      END IF;
      FOR v_i IN 1..v_num_cuotas LOOP
        v_fila_programada:=v_programado->'items'->(v_i-1);
        INSERT INTO public.pag_cuotas(
          id_plan_pago,id_estado_cuota,numero_cuota,
          fecha_vencimiento,monto_capital,monto_interes,
          monto_cuota,observaciones
        ) VALUES(
          v_plan,v_id_estado_cuota_pendiente,v_i,
          (v_fila_programada->>'fechaVencimiento')::date,
          (v_fila_programada->>'capital')::numeric,
          (v_fila_programada->>'interes')::numeric,
          (v_fila_programada->>'cuota')::numeric,
          'Cuota generada por contrato firmado - sistema frances V2'
        );
        v_cuotas_creadas:=v_cuotas_creadas+1;
      END LOOP;
      v_interes_acumulado:=(v_programado->>'interesTotal')::numeric;
      v_saldo_restante:=0;
    ELSE
    v_cuota_base:=trunc(v_capital/v_num_cuotas,2);
    SELECT
      (pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
       OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
        OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'),
      (pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'),
      CASE
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
          OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
          THEN 10::numeric/12
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
          OR pp.descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
          THEN 5::numeric/12
        ELSE coalesce(v_tasa_mensual,0)
      END
    INTO v_es_frances,v_frances_v2,v_tasa_aplicada
    FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=v_plan;
    IF v_es_frances THEN
      v_cuota_francesa:=CASE WHEN v_frances_v2 THEN round(v_capital*(10::numeric/1200)*power(1+(10::numeric/1200),v_num_cuotas)/(power(1+(10::numeric/1200),v_num_cuotas)-1),2) ELSE round(
          v_capital*(v_tasa_aplicada/100)*
          power(1+(v_tasa_aplicada/100),v_num_cuotas)/
          (power(1+(v_tasa_aplicada/100),v_num_cuotas)-1),2) END;
    END IF;
    v_saldo_restante:=v_capital;
    v_interes_acumulado:=0;

    FOR v_i IN 1..v_num_cuotas LOOP
      IF v_es_frances THEN
        v_interes_cuota:=CASE WHEN v_frances_v2 THEN round(v_saldo_restante*10/1200,2) ELSE round(v_saldo_restante*v_tasa_aplicada/100,2) END;
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_saldo_restante
          ELSE v_cuota_francesa-v_interes_cuota
        END;
      ELSE
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_capital-v_cuota_base*(v_num_cuotas-1)
          ELSE v_cuota_base
        END;
      END IF;

      IF v_importe_cuota <= 0 THEN
        RAISE EXCEPTION 'PLAN_INCONSISTENTE|Importe de cuota invalido.';
      END IF;

      v_interes_cuota:=CASE WHEN v_frances_v2 THEN round(v_saldo_restante*10/1200,2) ELSE round(v_saldo_restante*v_tasa_aplicada/100,2) END;
      v_saldo_restante:=round(v_saldo_restante-v_importe_cuota,2);
      v_interes_acumulado:=v_interes_acumulado+v_interes_cuota;

      INSERT INTO public.pag_cuotas(
        id_plan_pago,id_estado_cuota,numero_cuota,
        fecha_vencimiento,monto_capital,monto_interes,
        monto_cuota,observaciones
      ) VALUES (
        v_plan,v_id_estado_cuota_pendiente,v_i,
        (p_fecha_firma + make_interval(months=>v_i))::date,
        v_importe_cuota,v_interes_cuota,v_importe_cuota+v_interes_cuota,
        'Cuota generada por contrato firmado'
      );
      v_cuotas_creadas:=v_cuotas_creadas+1;
    END LOOP;

    END IF;
    IF v_interes_acumulado<>coalesce(v_interes_previsto,0)
       OR v_saldo_restante<>0 THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Intereses del cronograma no coinciden con el plan pactado.';
    END IF;
  END IF;

  UPDATE public.ven_contratos_archivos
  SET observaciones='Documento firmado revisado y aprobado manualmente',
      fecha_documento=(p_fecha_firma::timestamp AT TIME ZONE 'UTC'),
      fecha_actualizacion=now()
  WHERE id_contrato_archivo=p_archivo;

  INSERT INTO public.ven_contratos_aprobaciones(
    id_contrato,id_contrato_archivo,id_usuario_aprobacion,
    fecha_firma,firma_revisada,observaciones
  ) VALUES(
    p_contrato,p_archivo,p_actor,p_fecha_firma,true,btrim(p_observaciones)
  ) RETURNING id_aprobacion INTO v_aprobacion;

  SELECT id_tipo_seguimiento INTO v_id_tipo_seguimiento
  FROM public.cfg_tipos_seguimiento WHERE codigo='OTRO' AND activo=true;

  IF v_id_tipo_seguimiento IS NOT NULL THEN
    INSERT INTO public.crm_seguimientos(
      id_prospecto,id_tipo_seguimiento,asunto,detalle,resultado,
      requiere_seguimiento,id_usuario_registro
    ) VALUES(
      v_prospecto,v_id_tipo_seguimiento,
      'Firma contractual aprobada',
      'Contrato '||v_codigo_contrato||', venta '||v_codigo_venta||
      ', archivo '||p_archivo::text||'; aprobado por usuario '||p_actor::text,
      'Comprador convertido',false,p_actor
    );
  END IF;

  -- El credito del pago es atomico con la firma contractual.
  v_pago_separacion := public.sp_crm_aplicar_separacion_a_venta_v1(p_actor,v_venta);

  RETURN jsonb_build_object(
    'success',true,
    'pagoSeparacion',v_pago_separacion,
    'idContrato',p_contrato,'codigoContrato',v_codigo_contrato,
    'idVenta',v_venta,'codigoVenta',v_codigo_venta,
    'idContratoArchivo',p_archivo,'idAprobacion',v_aprobacion,
    'idProspecto',v_prospecto,'idLote',v_lote,
    'estadoContrato','VIGENTE','estadoVenta','CONTRATADA',
    'estadoLote','VENDIDO','esComprador',true,
    'idPlanPago',v_plan,'cuotasGeneradas',v_cuotas_creadas,
    'mensaje','Contrato aprobado y prospecto convertido a comprador.'
  );
END;
$function$;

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
 ), roles_actor AS (
 SELECT r.codigo FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol)
 WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
 ), pagos_portal AS (
 SELECT 'pago-cliente:'||v.id_voucher id,p.id_venta,v.fecha_carga fecha,p.monto,
 CASE WHEN i.id_voucher IS NOT NULL THEN 'Pago de inicial recibido' WHEN c.modalidad_portal='ADELANTO' THEN 'Adelanto de cuotas recibido' ELSE 'Pago de cuota recibido' END titulo,
 CASE WHEN i.id_voucher IS NOT NULL THEN '/finanzas?tab=ingresos&subtab=ventas&venta='||p.id_venta||'&codigo='||ve.codigo ELSE '/finanzas?tab=ingresos&subtab=cuotas&voucher='||v.id_voucher||'&codigo='||v.codigo END ruta_finanzas
 FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago) JOIN public.ven_ventas ve USING(id_venta)
 LEFT JOIN LATERAL (SELECT c.id_voucher,c.modalidad_portal,c.id_actor FROM public.pag_cargas_voucher_cuota c WHERE c.id_voucher=v.id_voucher AND c.id_pago=p.id_pago LIMIT 1) c ON true
 LEFT JOIN LATERAL (SELECT i.id_voucher,i.id_actor FROM public.pag_cargas_voucher_inicial_v1 i WHERE i.id_voucher=v.id_voucher AND i.id_pago=p.id_pago LIMIT 1) i ON true
 WHERE v.fecha_carga>=now()-interval '30 days' AND p.id_venta IS NOT NULL
 AND (c.id_voucher IS NOT NULL OR i.id_voucher IS NOT NULL)
 UNION ALL
 SELECT 'prepago-cliente:'||e.id_carga,a.id_venta,e.recibido_en,e.monto_declarado,
 CASE WHEN a.modalidad='LIQUIDACION_TOTAL' THEN 'Liquidación anticipada recibida' ELSE 'Amortización recibida' END,
 '/finanzas?tab=ingresos&subtab=amortizaciones&solicitud='||a.id_solicitud
 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 a JOIN sgi_finanzas_privado.pag_evidencias_prepago_v1 e USING(id_solicitud)
 WHERE e.recibido_en>=now()-interval '30 days' AND e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA')
 ), avisos AS (
  SELECT p.id,p.titulo,ve.codigo||' · S/ '||to_char(p.monto,'FM999999999990.00')||' · Comprobante registrado por el cliente.',p.fecha,
   CASE WHEN EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR'))
        AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN p.ruta_finanzas
        ELSE '/crm?comprador='||tit.codigo END ruta
  FROM pagos_portal p JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
  LEFT JOIN LATERAL (SELECT cl.codigo FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente)
    WHERE vc.id_venta=p.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) tit ON true
  WHERE EXISTS(SELECT 1 FROM actor) AND (
    (EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR')) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false))
    OR (tit.codigo IS NOT NULL AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.view'::varchar),false)
        AND public.fn_crm_puede_consultar_venta_v1(p_actor,p.id_venta)
        AND (EXISTS(SELECT 1 FROM roles_actor WHERE codigo='SUPERVISOR_COMERCIAL')
          OR (EXISTS(SELECT 1 FROM roles_actor WHERE codigo='ASESOR') AND EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN actor a ON a.id_asesor=va.id_asesor WHERE va.id_venta=p.id_venta AND va.es_principal))))
  )
  UNION
  SELECT 'voucher-subsanado:'||o.id_observacion,'Comprobante subsanado por cliente',ve.codigo||' · '||v.codigo||' · Nueva revisión financiera pendiente.',o.subsanado_en,
  '/finanzas?tab=ingresos&subtab=cuotas&voucher='||v.id_voucher||'&codigo='||sgi_finanzas_privado.fn_codigo_fin_v1('VOU',CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_voucher=v.id_voucher) THEN 'CUO' ELSE 'INI' END,v.id_voucher,v.fecha_creacion)
  FROM sgi_finanzas_privado.voucher_observaciones_portal_v1 o JOIN public.pag_vouchers v USING(id_voucher) JOIN public.pag_pagos p ON p.id_pago=o.id_pago JOIN public.ven_ventas ve USING(id_venta)
  WHERE o.subsanado_en>=now()-interval '30 days' AND EXISTS(SELECT 1 FROM actor) AND EXISTS(SELECT 1 FROM roles_actor WHERE codigo IN ('FINANZAS','GERENCIA','ADMINISTRADOR')) AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
  UNION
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
  SELECT 'venta-nueva:'||v.id_venta,'Nueva venta por revisar',
     v.codigo||' · '||l.codigo||' · Comprobante pendiente de revisión financiera.',c.fecha,
     '/finanzas?tab=ingresos&subtab=ventas&venta='||v.id_venta||'&codigo='||v.codigo
   FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta)
   JOIN public.inm_lotes l USING(id_lote)
   JOIN LATERAL (
     SELECT max(vc.fecha_carga) fecha FROM public.ven_ventas_comprobantes vc
     WHERE vc.id_venta=v.id_venta AND vc.estado_revision='PENDIENTE'
       AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
                      WHERE s.id_comprobante_resultado=vc.id_comprobante AND s.finalizado_en IS NOT NULL)
   ) c ON c.fecha IS NOT NULL
   WHERE e.codigo='PENDIENTE' AND c.fecha>=now()-interval '30 days'
     AND EXISTS(SELECT 1 FROM actor)
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
     AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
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
    v.codigo||' · Comprobante corregido, pendiente de nueva revisión.',s.finalizado_en,'/finanzas?tab=ingresos&subtab=ventas&venta='||v.id_venta||'&codigo='||v.codigo
  FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
  JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_estados_venta e USING(id_estado_venta)
  JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=s.id_comprobante_resultado
  WHERE s.finalizado_en IS NOT NULL AND c.estado_revision='PENDIENTE' AND e.codigo IN ('PENDIENTE','CONTRATADA')
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
    AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
    AND EXISTS(SELECT 1 FROM actor)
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

REVOKE ALL ON FUNCTION public.sp_crm_aprobar_firma_contrato_v8(bigint,bigint,bigint,date,boolean,varchar), public.sp_crm_avisos_comerciales_v1(bigint) FROM PUBLIC,anon,authenticated;
COMMIT;
