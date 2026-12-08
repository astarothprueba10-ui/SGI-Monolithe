-- 279: relaciona las cuotas por numero contractual en planes versionados.
CREATE OR REPLACE FUNCTION public.sp_crm_cronograma_venta_v4(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_cronograma jsonb;
 v_saldo jsonb;
 v_item jsonb;
 v_saldo_cuota jsonb;
 v_estado jsonb;
 v_items jsonb:='[]'::jsonb;
 v_fecha_corte date:=(now() AT TIME ZONE 'America/Lima')::date;
 v_pendientes integer:=0;
 v_parciales integer:=0;
 v_vencidas integer:=0;
 v_pagadas integer:=0;
 v_anuladas integer:=0;
 v_sustituidas integer:=0;
 v_proximas integer:=0;
 v_cuotas_atrasadas integer:=0;
 v_monto_vencido numeric:=0;
 v_monto_proximo numeric:=0;
 v_discrepancias integer:=0;
BEGIN
 -- V3 revisa permiso por actor/venta y estado de aprobacion contractual.
 v_cronograma:=public.sp_crm_cronograma_venta_v3(p_actor,p_venta);
 IF v_cronograma->>'tipoCronograma'<>'REGISTRADO' THEN
   RETURN v_cronograma||jsonb_build_object(
     'fechaCorte',to_char(v_fecha_corte,'YYYY-MM-DD'),
     'fuenteEstados','SIN_CUOTAS_EXIGIBLES',
     'cuotasPendientes',0,'cuotasParciales',0,
     'cuotasVencidas',0,'cuotasPagadas',0,'cuotasProximas',0,
     'cuotasAtrasadas',0,'montoVencido',0,'montoProximo',0);
 END IF;

 -- Misma fuente autorizada del 5.2.4: un voucher o una fecha de pago
 -- no bastan; solo se descuentan aplicaciones de pagos confirmados.
 v_saldo:=public.sp_crm_saldo_venta_v1(p_actor,p_venta);
 IF v_saldo->>'estadoPlan' IN('ANULADO','RESUELTO') THEN
   RETURN v_cronograma||jsonb_build_object(
     'fechaCorte',to_char(v_fecha_corte,'YYYY-MM-DD'),
     'fuenteEstados','HISTORICO_NO_EXIGIBLE',
     'cuotasPendientes',0,'cuotasParciales',0,
     'cuotasVencidas',0,'cuotasPagadas',0,
     'cuotasAnuladas',0,'cuotasProximas',0,'cuotasAtrasadas',0,
     'montoVencido',0,'montoProximo',0,
     'advertenciaEstados','Plan cerrado: la tabla conserva el historial y no representa cuotas exigibles.');
 END IF;
 IF v_saldo->>'tipoSaldo'<>'FINANCIADA'
    OR COALESCE(v_saldo->>'estadoPlan','') NOT IN('ACTIVO','COMPLETADO')
    OR (v_saldo->>'numeroCuotasRegistradas')::int
        <>jsonb_array_length(v_cronograma->'items')
 THEN
   RAISE EXCEPTION 'PLAN_INCONSISTENTE|No es posible clasificar cuotas de este plan.';
 END IF;
 FOR v_item IN SELECT value FROM jsonb_array_elements(v_cronograma->'items')
 LOOP
   SELECT value INTO v_saldo_cuota
   FROM jsonb_array_elements(v_saldo->'cuotas')
   WHERE (CASE WHEN v_saldo ? 'prepago' THEN sgi_finanzas_privado.fn_prepago_numero_contractual_v1((value->>'idCuota')::bigint)
          ELSE (value->>'numero')::int END)=(v_item->>'numero')::int
   LIMIT 1;
   IF v_saldo_cuota IS NULL THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|La cuota registrada no aparece en el saldo financiero.';
   END IF;
   v_estado:=public.fn_crm_clasificar_cuota_v1(
      v_saldo_cuota->>'estadoRegistrado',
      (v_item->>'cuota')::numeric,
      (v_saldo_cuota->>'abonadoConfirmado')::numeric,
      (v_item->>'fechaVencimiento')::date,
      v_fecha_corte);
   v_items:=v_items||jsonb_build_array(v_item||v_estado);
   IF v_estado->>'estado'='PAGADA' THEN
      v_pagadas:=v_pagadas+1;
   ELSIF v_estado->>'estado'='PARCIAL' THEN
      v_parciales:=v_parciales+1;
   ELSIF v_estado->>'estado'='VENCIDA' THEN
      v_vencidas:=v_vencidas+1;
   ELSIF v_estado->>'estado'='PENDIENTE' THEN
      v_pendientes:=v_pendientes+1;
   ELSIF v_estado->>'estado'='SUSTITUIDA' THEN
      v_sustituidas:=v_sustituidas+1;
   ELSIF v_estado->>'estado'='ANULADA' THEN
      v_anuladas:=v_anuladas+1;
   END IF;
   IF (v_estado->>'cuotaAtrasada')::boolean THEN
      v_cuotas_atrasadas:=v_cuotas_atrasadas+1;
      v_monto_vencido:=v_monto_vencido+(v_estado->>'saldoCuota')::numeric;
   END IF;
   IF (v_estado->>'proxima7Dias')::boolean THEN
      v_proximas:=v_proximas+1;
      v_monto_proximo:=v_monto_proximo+(v_estado->>'saldoCuota')::numeric;
   END IF;
   IF (v_estado->>'estadoDifiereRegistro')::boolean THEN
      v_discrepancias:=v_discrepancias+1;
   END IF;
   v_saldo_cuota:=NULL;
 END LOOP;
 RETURN v_cronograma||jsonb_build_object(
   'fechaCorte',to_char(v_fecha_corte,'YYYY-MM-DD'),
   'fuenteEstados','APLICACIONES_CONFIRMADAS',
   'items',v_items,
   'cuotasPendientes',v_pendientes,'cuotasParciales',v_parciales,
   'cuotasVencidas',v_vencidas,'cuotasPagadas',v_pagadas,
   'cuotasAnuladas',v_anuladas,'cuotasProximas',v_proximas,
   'cuotasAtrasadas',v_cuotas_atrasadas,
   'montoVencido',v_monto_vencido,'montoProximo',v_monto_proximo,
   'estadosDiferentesRegistro',v_discrepancias,
   'advertenciaEstados',CASE WHEN v_discrepancias>0 THEN
     'Hay estados almacenados que no coinciden con los pagos confirmados. Revisar antes de regularizar; no se modifico el historial.'
     ELSE NULL END)||CASE WHEN v_saldo ? 'prepago' THEN jsonb_build_object(
       'cuotasSustituidas',v_sustituidas,'prepago',v_saldo->'prepago') ELSE '{}'::jsonb END;
END;
$function$;
