-- 235: adapta lectores existentes preservando sus firmas y ACL. No activa prepagos.
BEGIN;
CREATE OR REPLACE FUNCTION public.fn_crm_clasificar_cuota_v1(p_estado_registrado text, p_monto_cuota numeric, p_abonado_confirmado numeric, p_fecha_vencimiento date, p_fecha_corte date)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado text;
 v_saldo numeric;
 v_atrasada boolean;
 v_dias integer;
 v_proxima boolean;
BEGIN
 IF p_fecha_corte IS NULL OR p_fecha_vencimiento IS NULL
    OR p_monto_cuota IS NULL OR p_monto_cuota<=0
    OR p_abonado_confirmado IS NULL OR p_abonado_confirmado<0
    OR p_abonado_confirmado>p_monto_cuota
    OR p_monto_cuota<>round(p_monto_cuota,2)
    OR p_abonado_confirmado<>round(p_abonado_confirmado,2)
 THEN RAISE EXCEPTION 'CUOTA_INCONSISTENTE|Datos de cuota o aplicaciones fuera de rango.'; END IF;
 v_saldo:=p_monto_cuota-p_abonado_confirmado;
 IF p_estado_registrado='SUSTITUIDA' THEN
   RETURN jsonb_build_object('estado','SUSTITUIDA','estadoCalculado','SUSTITUIDA',
     'estadoRegistrado',p_estado_registrado,'estadoDifiereRegistro',false,
     'abonadoConfirmado',p_abonado_confirmado,'saldoCuota',0,'saldoBruto',v_saldo,
     'cuotaAtrasada',false,'diasMora',0,'proxima7Dias',false);
 END IF;
 IF p_estado_registrado='ANULADA' THEN
   v_estado:='ANULADA';
 ELSIF v_saldo=0 THEN
   v_estado:='PAGADA';
 ELSIF p_abonado_confirmado>0 THEN
   v_estado:='PARCIAL';
 ELSIF p_fecha_vencimiento<p_fecha_corte THEN
   v_estado:='VENCIDA';
 ELSE
   v_estado:='PENDIENTE';
 END IF;

 v_atrasada:=v_saldo>0 AND p_estado_registrado<>'ANULADA'
   AND p_fecha_vencimiento<p_fecha_corte;
 v_dias:=CASE WHEN v_atrasada THEN p_fecha_corte-p_fecha_vencimiento ELSE 0 END;
 -- Incluye el propio dia de vencimiento: los atrasos empiezan al dia siguiente.
 v_proxima:=v_saldo>0 AND p_estado_registrado<>'ANULADA'
   AND p_fecha_vencimiento BETWEEN p_fecha_corte AND p_fecha_corte+7;
 RETURN jsonb_build_object(
   'estado',v_estado,
   'estadoCalculado',v_estado,
   'estadoRegistrado',p_estado_registrado,
   'estadoDifiereRegistro',v_estado IS DISTINCT FROM p_estado_registrado,
   'abonadoConfirmado',p_abonado_confirmado,
   'saldoCuota',v_saldo,
   'cuotaAtrasada',v_atrasada,
   'diasMora',v_dias,
   'proxima7Dias',v_proxima
 );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_fin_alertas_cuotas_base_v1(p_fecha_corte date)
 RETURNS TABLE(id_cuota bigint, id_plan_pago bigint, id_venta bigint, codigo_venta character varying, id_cliente bigint, id_persona bigint, comprador text, numero_cuota integer, fecha_vencimiento date, monto_cuota numeric, abonado_confirmado numeric, saldo_cuota numeric, estado_cuota text, tipo_alerta text, dias_mora integer, dias_para_vencer integer)
 LANGUAGE sql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
 SELECT
   c.id_cuota,pp.id_plan_pago,v.id_venta,v.codigo,
   titular.id_cliente,titular.id_persona,titular.comprador,
   c.numero_cuota,c.fecha_vencimiento,c.monto_cuota,
   pagos.abonado,
   (estado.resultado->>'saldoCuota')::numeric,
   estado.resultado->>'estado',
   CASE WHEN (estado.resultado->>'cuotaAtrasada')::boolean
        THEN 'CUOTA_VENCIDA' ELSE 'CUOTA_PROXIMA' END,
   (estado.resultado->>'diasMora')::integer,
   GREATEST(0,c.fecha_vencimiento-p_fecha_corte)
 FROM public.pag_cuotas c
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=c.id_plan_pago
    AND pp.es_vigente=true
 JOIN public.cfg_estados_plan_pago ep
    ON ep.id_estado_plan_pago=pp.id_estado_plan_pago AND ep.codigo='ACTIVO'
 JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
 JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
 LEFT JOIN LATERAL (
   SELECT vc.id_cliente,cl.id_persona,
          trim(concat_ws(' ',pr.nombres,pr.apellido_paterno,pr.apellido_materno)) comprador
   FROM public.ven_ventas_clientes vc
   JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
   JOIN public.core_personas pr ON pr.id_persona=cl.id_persona
   WHERE vc.id_venta=v.id_venta AND vc.titular=true
   ORDER BY vc.id_cliente LIMIT 1
 ) titular ON true
 LEFT JOIN LATERAL (
   SELECT COALESCE(sum(a.monto_aplicado),0)::numeric abonado
   FROM public.pag_aplicaciones_pago a
   JOIN public.cfg_tipos_aplicacion_pago t
      ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND t.codigo='CUOTA'
   JOIN public.pag_pagos pg ON pg.id_pago=a.id_pago
       AND pg.id_plan_pago=pp.id_plan_pago AND pg.id_venta=v.id_venta
   JOIN public.cfg_estados_pago est ON est.id_estado_pago=pg.id_estado_pago
       AND est.codigo='CONFIRMADO'
   WHERE a.id_cuota=c.id_cuota AND a.id_plan_pago=pp.id_plan_pago AND a.activo
 ) pagos ON true
 CROSS JOIN LATERAL (
   SELECT public.fn_crm_clasificar_cuota_v1(
       ec.codigo,c.monto_cuota,pagos.abonado,c.fecha_vencimiento,p_fecha_corte
   ) resultado
 ) estado
 WHERE p_fecha_corte IS NOT NULL
   AND ec.codigo<>'SUSTITUIDA'
   AND ((estado.resultado->>'cuotaAtrasada')::boolean
      OR (estado.resultado->>'proxima7Dias')::boolean);
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_saldo_venta_v1(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_codigo varchar;
 v_modalidad varchar;
 v_estado_venta varchar;
 v_id_cliente bigint;
 v_plan public.pag_planes_pago%ROWTYPE;
 v_estado_plan varchar;
 v_cuotas jsonb;
 v_num_cuotas integer;
 v_cuotas_monto numeric:=0;
 v_abonado_cuotas numeric:=0;
 v_abonado_inicial numeric:=0;
 v_pago_confirmado_sin_aplicar numeric:=0;
 v_saldo_plan numeric:=0;
 v_saldo_cuotas numeric:=0;
 v_inicial_por_conciliar numeric:=0;
 v_diferencia numeric:=0;
 v_alertas jsonb:='[]'::jsonb;
 v_prepago jsonb;
 v_versionado boolean:=false;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_venta IS NULL OR p_venta<=0
    OR NOT COALESCE(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false)
 THEN
   RAISE EXCEPTION 'VENTA_NO_DISPONIBLE|Venta fuera de la cartera autorizada.';
 END IF;
 SELECT v.codigo,m.codigo,ev.codigo,vc.id_cliente
 INTO v_codigo,v_modalidad,v_estado_venta,v_id_cliente
 FROM public.ven_ventas v
 JOIN public.cfg_modalidades_venta m ON m.id_modalidad_venta=v.id_modalidad_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 LEFT JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular=true
 WHERE v.id_venta=p_venta;
 IF v_codigo IS NULL THEN
   RAISE EXCEPTION 'VENTA_NO_DISPONIBLE|Venta no encontrada.';
 END IF;
 IF v_modalidad<>'FINANCIADA' THEN
   RETURN jsonb_build_object('idVenta',p_venta,'codigoVenta',v_codigo,
     'idCliente',v_id_cliente,'modalidad',v_modalidad,
     'tipoSaldo','NO_FINANCIADA','cuotas','[]'::jsonb);
 END IF;
 SELECT * INTO v_plan FROM public.pag_planes_pago
 WHERE id_venta=p_venta ORDER BY es_vigente DESC,numero_version DESC,id_plan_pago DESC
 LIMIT 1;
 IF v_plan.id_plan_pago IS NULL THEN
   RETURN jsonb_build_object('idVenta',p_venta,'codigoVenta',v_codigo,
     'idCliente',v_id_cliente,'modalidad',v_modalidad,
     'tipoSaldo','SIN_PLAN','cuotas','[]'::jsonb);
 END IF;
 SELECT codigo INTO v_estado_plan FROM public.cfg_estados_plan_pago
 WHERE id_estado_plan_pago=v_plan.id_estado_plan_pago;
 IF v_estado_plan IS NULL THEN
   RAISE EXCEPTION 'PLAN_INCONSISTENTE|Estado de plan inexistente.';
 END IF;

 v_versionado:=v_plan.capital_apertura_prepago IS NOT NULL OR EXISTS(
  SELECT 1 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e WHERE e.id_plan_anterior=v_plan.id_plan_pago);
 IF v_versionado THEN
  v_prepago:=sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta);
 END IF;

 -- Cada cuota: solo aplicaciones CUOTA activas, vinculadas al mismo plan,
 -- cuyo pago origen este CONFIRMADO. No se usan fecha_pago_completo ni vouchers.
 WITH cuotas_abonadas AS (
   SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,
          c.monto_capital,c.monto_interes,c.monto_cuota,
          ec.codigo estado_registrado,
          COALESCE(SUM(a.monto_aplicado) FILTER(
            WHERE a.activo AND tp.codigo='CUOTA' AND ep.codigo='CONFIRMADO'
               AND pg.id_plan_pago=v_plan.id_plan_pago
               AND pg.id_venta=p_venta
          ),0)::numeric abono
   FROM public.pag_cuotas c
   JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
   LEFT JOIN public.pag_aplicaciones_pago a
     ON a.id_cuota=c.id_cuota AND a.id_plan_pago=v_plan.id_plan_pago
   LEFT JOIN public.cfg_tipos_aplicacion_pago tp
     ON tp.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
   LEFT JOIN public.pag_pagos pg ON pg.id_pago=a.id_pago
   LEFT JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago
   WHERE c.id_plan_pago=v_plan.id_plan_pago
   GROUP BY c.id_cuota,c.numero_cuota,c.fecha_vencimiento,
            c.monto_capital,c.monto_interes,c.monto_cuota,ec.codigo
 )
 SELECT COUNT(*)::integer,
        COALESCE(SUM(monto_cuota),0),COALESCE(SUM(abono),0),
        COALESCE(jsonb_agg(jsonb_build_object(
          'idCuota',id_cuota,'numero',numero_cuota,
          'fechaVencimiento',to_char(fecha_vencimiento,'YYYY-MM-DD'),
          'capital',monto_capital,'interes',monto_interes,
          'montoCuota',monto_cuota,'abonadoConfirmado',abono,
          'saldoCuota',CASE WHEN estado_registrado='SUSTITUIDA' THEN 0 ELSE greatest(0,monto_cuota-abono) END,
          'estadoRegistrado',estado_registrado
        ) ORDER BY numero_cuota),'[]'::jsonb)
 INTO v_num_cuotas,v_cuotas_monto,v_abonado_cuotas,v_cuotas
 FROM cuotas_abonadas;

 IF EXISTS(
   SELECT 1 FROM public.pag_cuotas c
   JOIN LATERAL (
     SELECT COALESCE(SUM(a.monto_aplicado),0) abonado
     FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago tp
       ON tp.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     JOIN public.pag_pagos pg ON pg.id_pago=a.id_pago
     JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago
     WHERE a.id_cuota=c.id_cuota AND a.id_plan_pago=v_plan.id_plan_pago
       AND a.activo AND tp.codigo='CUOTA' AND ep.codigo='CONFIRMADO'
       AND pg.id_venta=p_venta AND pg.id_plan_pago=v_plan.id_plan_pago
   ) x ON true
   WHERE c.id_plan_pago=v_plan.id_plan_pago AND x.abonado>c.monto_cuota
 ) THEN
   RAISE EXCEPTION 'PAGO_INCONSISTENTE|Una cuota tiene pagos confirmados superiores a su importe.';
 END IF;

 -- La inicial adicional se reconoce solo con aplicaciones INICIAL (sin
 -- id_cuota); no se confunde con la reserva ni con pagos en revision.
 SELECT COALESCE(SUM(a.monto_aplicado),0)
 INTO v_abonado_inicial
 FROM public.pag_aplicaciones_pago a
 JOIN public.cfg_tipos_aplicacion_pago tp
   ON tp.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
 JOIN public.pag_pagos pg ON pg.id_pago=a.id_pago
 JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago
 WHERE a.id_plan_pago=v_plan.id_plan_pago AND a.id_cuota IS NULL
   AND a.activo AND tp.codigo='INICIAL' AND ep.codigo='CONFIRMADO'
   AND pg.id_plan_pago=v_plan.id_plan_pago AND pg.id_venta=p_venta;

 -- Una suma de aplicaciones puede exceder el pago incluso cuando cada
 -- cuota individual queda por debajo de su monto. Rechazar ese supuesto.
 IF EXISTS(
   SELECT 1 FROM public.pag_pagos pg
   JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago
   LEFT JOIN public.pag_aplicaciones_pago a ON a.id_pago=pg.id_pago
   WHERE pg.id_plan_pago=v_plan.id_plan_pago AND pg.id_venta=p_venta
     AND ep.codigo='CONFIRMADO'
   GROUP BY pg.id_pago,pg.monto
   HAVING COALESCE(SUM(a.monto_aplicado) FILTER(WHERE a.activo),0)>pg.monto
 ) THEN
   RAISE EXCEPTION 'PAGO_INCONSISTENTE|El total de aplicaciones supera el pago confirmado.';
 END IF;

 IF v_versionado THEN
   v_abonado_inicial:=(v_prepago->>'inicialConfirmadaHistorica')::numeric;
 END IF;
 IF v_abonado_inicial>v_plan.monto_inicial THEN
   RAISE EXCEPTION 'PAGO_INCONSISTENTE|Abonos de inicial superiores a la inicial adicional pactada.';
 END IF;

 -- Pago CONFIRMADO sin aplicar: caja aun NO imputada, no resta al saldo.
 -- Reserva, pagos de otra venta u otro plan no cuentan aqui.
 SELECT COALESCE(SUM(greatest(0,pg.monto-coalesce(ap.monto,0))),0)
 INTO v_pago_confirmado_sin_aplicar
 FROM public.pag_pagos pg
 JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=pg.id_estado_pago
 LEFT JOIN LATERAL (
   SELECT SUM(a.monto_aplicado) monto
   FROM public.pag_aplicaciones_pago a WHERE a.id_pago=pg.id_pago AND a.activo
 ) ap ON true
 WHERE pg.id_plan_pago=v_plan.id_plan_pago AND pg.id_venta=p_venta
   AND ep.codigo='CONFIRMADO';

 v_saldo_plan:=greatest(0,
    coalesce(v_plan.monto_total_financiado,
      v_plan.capital_financiado+coalesce(v_plan.monto_interes_total,0))
    -v_abonado_cuotas);
 v_saldo_cuotas:=greatest(0,v_cuotas_monto-v_abonado_cuotas);
 IF v_versionado THEN
   v_saldo_plan:=(v_prepago->>'saldoExigible')::numeric;
   v_saldo_cuotas:=v_saldo_plan;
   v_pago_confirmado_sin_aplicar:=(v_prepago->>'pagosConfirmadosSinAplicar')::numeric;
 END IF;
 v_inicial_por_conciliar:=greatest(0,v_plan.monto_inicial-v_abonado_inicial);
 v_diferencia:=CASE WHEN v_num_cuotas>0 THEN
   coalesce(v_plan.monto_total_financiado,
     v_plan.capital_financiado+coalesce(v_plan.monto_interes_total,0))
     -v_cuotas_monto ELSE 0 END;
 IF v_num_cuotas>0 AND v_num_cuotas<>v_plan.numero_cuotas THEN
   v_alertas:=v_alertas||jsonb_build_array('CUOTAS_INCOMPLETAS');
 END IF;
 IF v_estado_plan='PENDIENTE' AND v_num_cuotas>0 THEN
   v_alertas:=v_alertas||jsonb_build_array('CUOTAS_ANTES_DE_FIRMA');
 END IF;
 IF v_diferencia<>0 THEN
   v_alertas:=v_alertas||jsonb_build_array('DIFERENCIA_CRONOGRAMA_HISTORICO');
 END IF;
 IF v_pago_confirmado_sin_aplicar>0 THEN
   v_alertas:=v_alertas||jsonb_build_array('PAGO_CONFIRMADO_SIN_IMPUTAR');
 END IF;
 IF v_inicial_por_conciliar>0 THEN
   v_alertas:=v_alertas||jsonb_build_array('INICIAL_SIN_APLICACIONES_CONFIRMADAS_COMPLETAS');
 END IF;
 RETURN jsonb_build_object(
   'idVenta',p_venta,'codigoVenta',v_codigo,'idCliente',v_id_cliente,
   'modalidad',v_modalidad,'estadoVenta',v_estado_venta,
   'tipoSaldo','FINANCIADA','idPlanPago',v_plan.id_plan_pago,
   'estadoPlan',v_estado_plan,'numeroVersion',v_plan.numero_version,
   'cuotasExigibles',v_estado_plan='ACTIVO' AND v_num_cuotas>0,
   'inicialAdicionalPactada',v_plan.monto_inicial,
   'reservaAplicada',v_plan.monto_reserva_aplicada,
   'inicialTotalPactada',v_plan.monto_inicial+v_plan.monto_reserva_aplicada,
   'inicialAbonadaConfirmada',v_abonado_inicial,
   'inicialSinAplicacionConfirmada',v_inicial_por_conciliar,
   'capitalFinanciado',v_plan.capital_financiado,
   'interesTotal',v_plan.monto_interes_total,
   'totalPlanCuotas',coalesce(v_plan.monto_total_financiado,
      v_plan.capital_financiado+coalesce(v_plan.monto_interes_total,0)),
   'abonadoCuotasConfirmado',v_abonado_cuotas,
   'saldoFinanciamiento',v_saldo_plan,
   'montoCuotasRegistradas',v_cuotas_monto,
   'saldoCuotasRegistradas',v_saldo_cuotas,
   'diferenciaCronograma',v_diferencia,
   'pagosConfirmadosSinAplicar',v_pago_confirmado_sin_aplicar,
   'numeroCuotasRegistradas',v_num_cuotas,'numeroCuotasPactadas',v_plan.numero_cuotas,
   'alertasConciliacion',v_alertas,'cuotas',v_cuotas)||CASE WHEN v_versionado THEN jsonb_build_object('prepago',v_prepago - 'cuotas') ELSE '{}'::jsonb END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_cronograma_venta_v3(p_actor bigint, p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_plan public.pag_planes_pago%ROWTYPE;
 v_codigo text;
 v_estado_plan text;
 v_cuotas jsonb;
 v_registros integer;
 v_calculo jsonb;
 v_fecha_base date;
 v_tasa numeric:=10::numeric/1200;
 v_mensual numeric;
BEGIN
 IF NOT COALESCE(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false)
 THEN
   RAISE EXCEPTION 'VENTA_NO_DISPONIBLE|Venta fuera de su cartera autorizada.';
 END IF;
 SELECT codigo INTO v_codigo FROM public.ven_ventas WHERE id_venta=p_venta;
 SELECT * INTO v_plan FROM public.pag_planes_pago
 WHERE id_venta=p_venta ORDER BY es_vigente DESC,numero_version DESC,id_plan_pago DESC
 LIMIT 1;
 IF v_plan.id_plan_pago IS NULL THEN
   RETURN jsonb_build_object('idVenta',p_venta,'codigoVenta',v_codigo,
     'tipoCronograma','SIN_PLAN','items','[]'::jsonb);
 END IF;
 SELECT codigo INTO v_estado_plan FROM public.cfg_estados_plan_pago
 WHERE id_estado_plan_pago=v_plan.id_estado_plan_pago;
 SELECT count(*) INTO v_registros FROM public.pag_cuotas
 WHERE id_plan_pago=v_plan.id_plan_pago;

 IF v_estado_plan='PENDIENTE' AND v_registros>0 THEN
   RAISE EXCEPTION 'PLAN_INCONSISTENTE|Un plan pendiente no puede contener cuotas exigibles.';
 END IF;
 IF v_registros>0 AND (v_plan.capital_apertura_prepago IS NOT NULL OR COALESCE(
      v_plan.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%',false))
 THEN
   IF v_registros<>v_plan.numero_cuotas
      OR (SELECT COALESCE(SUM(monto_capital),0) FROM public.pag_cuotas
          WHERE id_plan_pago=v_plan.id_plan_pago)<>coalesce(v_plan.capital_apertura_prepago,v_plan.capital_financiado)
      OR (SELECT COALESCE(SUM(monto_interes),0) FROM public.pag_cuotas
          WHERE id_plan_pago=v_plan.id_plan_pago)<>v_plan.monto_interes_total
      OR (SELECT COALESCE(SUM(monto_cuota),0) FROM public.pag_cuotas
          WHERE id_plan_pago=v_plan.id_plan_pago)<>v_plan.monto_total_financiado
   THEN
     RAISE EXCEPTION 'PLAN_INCONSISTENTE|El cronograma firmado V2 tiene cuotas incompletas o diferencias monetarias.';
   END IF;
 END IF;
 IF v_registros>0 THEN

   SELECT COALESCE(jsonb_agg(jsonb_build_object(
     'numero',c.numero_cuota,
     'fechaVencimiento',to_char(c.fecha_vencimiento,'YYYY-MM-DD'),
     'capital',c.monto_capital,'interes',c.monto_interes,
     'cuota',c.monto_cuota,'estado',e.codigo,
     'fechaPagoCompleto',c.fecha_pago_completo
   ) ORDER BY c.numero_cuota),'[]'::jsonb)
   INTO v_cuotas FROM public.pag_cuotas c
   JOIN public.cfg_estados_cuota e ON e.id_estado_cuota=c.id_estado_cuota
   WHERE c.id_plan_pago=v_plan.id_plan_pago;
   RETURN jsonb_build_object(
     'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
     'tipoCronograma','REGISTRADO','numeroCuotas',v_plan.numero_cuotas,
     'capitalFinanciado',v_plan.capital_financiado,
     'interesTotal',v_plan.monto_interes_total,
     'totalCuotas',v_plan.monto_total_financiado,
     'fechaPrimeraCuota',v_plan.fecha_primera_cuota,
     'items',v_cuotas)||CASE WHEN v_plan.capital_apertura_prepago IS NOT NULL THEN
     jsonb_build_object('capitalApertura',v_plan.capital_apertura_prepago,'numeroVersion',v_plan.numero_version)
     ELSE '{}'::jsonb END;
 END IF;

 -- Nunca mostrar como exigible un plan pendiente y nunca presentar un
 -- plan activo SIN cuotas como si fuera una proyeccion valida.
 IF v_estado_plan IS DISTINCT FROM 'PENDIENTE'
    OR v_plan.fecha_primera_cuota IS NULL
    OR v_plan.capital_financiado<=0
    OR v_plan.numero_cuotas NOT BETWEEN 1 AND 36
    OR NOT COALESCE(v_plan.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_%',false)
 THEN
   RETURN jsonb_build_object(
     'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
     'tipoCronograma','SIN_CUOTAS',
     'numeroCuotas',v_plan.numero_cuotas,
     'fechaPrimeraCuota',v_plan.fecha_primera_cuota,
     'items','[]'::jsonb);
 END IF;

 v_fecha_base:=coalesce(v_plan.fecha_inicio,
        (v_plan.fecha_primera_cuota-interval '1 month')::date);
 IF v_plan.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%' THEN
   v_calculo:=public.fn_crm_generar_cronograma_frances_v2(
     v_plan.monto_venta,v_plan.monto_reserva_aplicada,v_plan.monto_inicial,
     v_plan.numero_cuotas,v_fecha_base);
   IF (v_calculo->>'capitalFinanciado')::numeric<>v_plan.capital_financiado
      OR (v_calculo->>'interesTotal')::numeric<>v_plan.monto_interes_total
      OR (v_calculo->>'totalCuotas')::numeric<>v_plan.monto_total_financiado
   THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|El cronograma proyectado no coincide con el plan pactado.';
   END IF;
   RETURN jsonb_build_object(
     'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
     'tipoCronograma','PROYECTADO','numeroCuotas',v_plan.numero_cuotas,
     'capitalFinanciado',v_plan.capital_financiado,
     'interesTotal',v_plan.monto_interes_total,
     'totalCuotas',v_plan.monto_total_financiado,
     'fechaPrimeraCuota',v_calculo->'fechaPrimeraCuota',
     'tasaAnualNominal',10,
     'advertencia','Proyeccion orientativa no exigible. La aprobacion del contrato fija la fecha base de vencimientos.',
     'items',v_calculo->'items');
 END IF;

 -- La proyeccion de V1 preserva su tasa y redondeo historicos.
 -- Solo se corrige la generacion de fechas: se anclan al primer dia base.
 v_mensual:=round(v_plan.capital_financiado*v_tasa/
     (1-power(1+v_tasa,-v_plan.numero_cuotas)),2);
 WITH RECURSIVE amort(n,saldo_inicio,interes,capital,cuota) AS (
   SELECT 1,(v_plan.capital_financiado+0::numeric),
     round(v_plan.capital_financiado*v_tasa,2),
     CASE WHEN v_plan.numero_cuotas=1 THEN v_plan.capital_financiado
        ELSE round(v_mensual-round(v_plan.capital_financiado*v_tasa,2),2) END,
     CASE WHEN v_plan.numero_cuotas=1 THEN
       v_plan.capital_financiado+round(v_plan.capital_financiado*v_tasa,2)
       ELSE v_mensual END
   UNION ALL
   SELECT a.n+1,r.saldo,round(r.saldo*v_tasa,2),
      CASE WHEN a.n+1=v_plan.numero_cuotas THEN r.saldo
      ELSE least(r.saldo,round(v_mensual-round(r.saldo*v_tasa,2),2)) END,
      CASE WHEN a.n+1=v_plan.numero_cuotas
      THEN r.saldo+round(r.saldo*v_tasa,2) ELSE v_mensual END
   FROM amort a
   CROSS JOIN LATERAL(SELECT greatest(0,a.saldo_inicio-a.capital) saldo) r
   WHERE a.n<v_plan.numero_cuotas
 )
 SELECT COALESCE(jsonb_agg(jsonb_build_object(
   'numero',n,
   'fechaVencimiento',to_char((v_fecha_base+make_interval(months=>n))::date,'YYYY-MM-DD'),
   'capital',capital,'interes',interes,'cuota',cuota,'estado','PROYECTADA'
 ) ORDER BY n),'[]'::jsonb) INTO v_cuotas
 FROM amort;
 RETURN jsonb_build_object(
   'idVenta',p_venta,'codigoVenta',v_codigo,'codigoPlan',v_plan.codigo,
   'tipoCronograma','PROYECTADO','numeroCuotas',v_plan.numero_cuotas,
   'capitalFinanciado',v_plan.capital_financiado,
   'fechaPrimeraCuota',to_char((v_fecha_base+interval '1 month')::date,'YYYY-MM-DD'),
   'tasaAnualNominal',10,
   'advertencia','Proyeccion historica no exigible. Las cuotas definitivas requieren aprobacion de firma.',
   'items',v_cuotas);
END;
$function$;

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
   WHERE (value->>'numero')::int=(v_item->>'numero')::int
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

CREATE OR REPLACE FUNCTION public.sp_fin_cartera_backoffice_v3(p_actor bigint, p_vista text DEFAULT 'PLANES'::text, p_busqueda text DEFAULT ''::text, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_desde timestamp with time zone DEFAULT NULL::timestamp with time zone, p_hasta_exclusivo timestamp with time zone DEFAULT NULL::timestamp with time zone, p_proyecto text DEFAULT ''::text, p_lote text DEFAULT ''::text, p_estado text DEFAULT ''::text, p_tabla_desde date DEFAULT NULL::date, p_tabla_hasta date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_fila record;
 v_cuota jsonb;
 v_saldo jsonb;
 v_crono jsonb;
 v_planes jsonb := '[]'::jsonb;
 v_cuotas jsonb := '[]'::jsonb;
 v_filtrado jsonb;
 v_pagina_items jsonb;
 v_catalogo_proyectos jsonb;
 v_catalogo_lotes jsonb;
 v_estado_filtro text;
 v_filtro text := lower(btrim(coalesce(p_busqueda,'')));
 v_exigible boolean;
 v_total_planes integer := 0;
 v_total_cuotas integer := 0;
 v_saldo_total numeric := 0;
 v_inicial_conciliar numeric := 0;
 v_capital_total numeric := 0;
 v_monto_vencido numeric := 0;
 v_monto_proximo numeric := 0;
BEGIN
 IF p_actor IS NULL OR p_actor<=0
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'::varchar),false)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'financing.view'::varchar),false)
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|Requiere ventas y financiamiento.'; END IF;
 IF p_vista NOT IN ('PLANES','CUOTAS') OR length(v_filtro)>120
   OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
   OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
  OR p_desde IS NULL OR p_hasta_exclusivo IS NULL
  OR p_desde >= p_hasta_exclusivo
  OR p_hasta_exclusivo > p_desde + interval '15 years'
  OR length(btrim(coalesce(p_proyecto,''))) > 160
  OR length(btrim(coalesce(p_lote,''))) > 100
  OR coalesce(p_estado,'') NOT IN ('','ACTIVO','COMPLETADO','PENDIENTE_FIRMA','ANULADO')
  OR (p_tabla_desde IS NOT NULL AND p_tabla_hasta IS NOT NULL AND p_tabla_desde > p_tabla_hasta)
 THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Filtros o fechas de cartera invalidos.'; END IF;

 FOR v_fila IN
   SELECT v.id_venta,v.codigo AS codigo_venta,ev.codigo AS estado_venta,
     pp.id_plan_pago,pp.codigo AS codigo_plan,pp.numero_cuotas,
     pp.monto_venta,pp.capital_financiado,pp.monto_interes_total,
     pp.monto_inicial,pp.monto_reserva_aplicada,pp.tasa_interes_pct,
     ep.codigo AS estado_plan,
     to_char((coalesce(v.fecha_venta,v.fecha_creacion) AT TIME ZONE 'America/Lima')::date,'YYYY-MM-DD') AS fecha_venta,
     concat_ws(' ',persona.nombres,persona.apellido_paterno,persona.apellido_materno) AS comprador,
     coalesce(l.codigo,'') AS lote, coalesce(proy.nombre,'') AS proyecto
   FROM public.ven_ventas v
   JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
   JOIN LATERAL (SELECT p.* FROM public.pag_planes_pago p
     WHERE p.id_venta=v.id_venta
     ORDER BY p.es_vigente DESC,p.numero_version DESC,p.id_plan_pago DESC LIMIT 1) pp ON true
   JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
   LEFT JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular IS TRUE
   LEFT JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
   LEFT JOIN public.core_personas persona ON persona.id_persona=cl.id_persona
   LEFT JOIN public.inm_lotes l ON l.id_lote=v.id_lote
   LEFT JOIN public.inm_proyectos proy ON proy.id_proyecto=l.id_proyecto
   WHERE public.fn_crm_puede_consultar_venta_v1(p_actor,v.id_venta)
     AND coalesce(v.fecha_venta,v.fecha_creacion) >= p_desde
     AND coalesce(v.fecha_venta,v.fecha_creacion) < p_hasta_exclusivo
   ORDER BY v.id_venta DESC
 LOOP
   v_saldo := public.sp_crm_saldo_venta_v1(p_actor,v_fila.id_venta);
   IF v_saldo->>'tipoSaldo'<>'FINANCIADA' THEN CONTINUE; END IF;
   v_crono := public.sp_crm_cronograma_venta_v4(p_actor,v_fila.id_venta);
   v_exigible := v_fila.estado_plan IN ('ACTIVO','COMPLETADO')
     AND v_crono->>'tipoCronograma'='REGISTRADO'
     AND v_crono->>'fuenteEstados'='APLICACIONES_CONFIRMADAS';

   IF v_exigible THEN
     v_saldo_total := v_saldo_total + coalesce((v_saldo->>'saldoFinanciamiento')::numeric,0);
     v_inicial_conciliar := v_inicial_conciliar + coalesce((v_saldo->>'inicialSinAplicacionConfirmada')::numeric,0);
     v_capital_total := v_capital_total + coalesce((v_saldo->>'capitalFinanciado')::numeric,0);
     v_monto_vencido := v_monto_vencido + coalesce((v_crono->>'montoVencido')::numeric,0);
     v_monto_proximo := v_monto_proximo + coalesce((v_crono->>'montoProximo')::numeric,0);
   END IF;

   -- Usar la misma categoría de estado que presenta la tabla, no la vigencia de cuotas aislada.
   v_estado_filtro := CASE
     WHEN v_fila.estado_plan = 'ANULADO' THEN 'ANULADO'
     WHEN v_fila.estado_plan = 'COMPLETADO' AND v_exigible THEN 'COMPLETADO'
     WHEN NOT v_exigible THEN 'PENDIENTE_FIRMA'
     ELSE 'ACTIVO'
   END;
   -- Un plan sin contrato firmado se muestra como pendiente, nunca como deuda exigible.
   v_planes := v_planes || jsonb_build_array(jsonb_build_object(
      'idVenta',v_fila.id_venta,'codigoVenta',v_fila.codigo_venta,
      'fechaVenta',v_fila.fecha_venta,
      'idPlanPago',v_fila.id_plan_pago,'codigoPlan',v_fila.codigo_plan,
      'comprador',coalesce(v_fila.comprador,'Sin titular'),
      'lote',v_fila.lote,'proyecto',v_fila.proyecto,
      'estadoVenta',v_fila.estado_venta,'estadoPlan',v_fila.estado_plan,
      'estadoFiltro',v_estado_filtro,
      'numeroCuotas',v_fila.numero_cuotas,'precioVenta',v_fila.monto_venta,
      'capitalFinanciado',v_fila.capital_financiado,'interesTotal',v_fila.monto_interes_total,
      'inicialAdicional',v_fila.monto_inicial,'reservaAplicada',v_fila.monto_reserva_aplicada,
      'tasaInteresPct',v_fila.tasa_interes_pct,'cuotasExigibles',v_exigible,
      'saldoFinanciamiento',CASE WHEN v_exigible THEN coalesce((v_saldo->>'saldoFinanciamiento')::numeric,0) ELSE 0 END,
      'inicialPorConciliar',CASE WHEN v_exigible THEN coalesce((v_saldo->>'inicialSinAplicacionConfirmada')::numeric,0) ELSE 0 END,
      'totalCuotas',coalesce((v_saldo->>'totalPlanCuotas')::numeric,0),
      'fechaPrimeraCuota',v_crono->>'fechaPrimeraCuota'
   )||CASE WHEN v_saldo ? 'prepago' THEN jsonb_build_object('prepago',v_saldo->'prepago') ELSE '{}'::jsonb END);
   v_total_planes := v_total_planes+1;

   IF v_exigible THEN
     FOR v_cuota IN SELECT value FROM jsonb_array_elements(v_crono->'items')
     LOOP
       IF coalesce(v_cuota->>'estadoCalculado',v_cuota->>'estado')='SUSTITUIDA' THEN CONTINUE; END IF;
       v_cuotas := v_cuotas || jsonb_build_array(jsonb_build_object(
         'idVenta',v_fila.id_venta,'codigoVenta',v_fila.codigo_venta,
         'fechaVenta',v_fila.fecha_venta,'estadoFiltro',v_estado_filtro,
         'idPlanPago',v_fila.id_plan_pago,'comprador',coalesce(v_fila.comprador,'Sin titular'),
         'lote',v_fila.lote,'proyecto',v_fila.proyecto,
         'numero', (v_cuota->>'numero')::integer,
         'fechaVencimiento',v_cuota->>'fechaVencimiento',
         'montoCuota',coalesce((v_cuota->>'cuota')::numeric,0),
         'capital',coalesce((v_cuota->>'capital')::numeric,0),
         'interes',coalesce((v_cuota->>'interes')::numeric,0),
         'abonadoConfirmado',coalesce((v_cuota->>'abonadoConfirmado')::numeric,0),
         'saldoCuota',coalesce((v_cuota->>'saldoCuota')::numeric,0),
         'estado',coalesce(v_cuota->>'estadoCalculado',v_cuota->>'estado'),
         'cuotaAtrasada',coalesce((v_cuota->>'cuotaAtrasada')::boolean,false),
         'proxima7Dias',coalesce((v_cuota->>'proxima7Dias')::boolean,false)
       ));
       v_total_cuotas := v_total_cuotas+1;
     END LOOP;
   END IF;
 END LOOP;

 -- Catálogos calculados con TODAS las ventas autorizadas del período, antes
 -- de la búsqueda y la paginación; los filtros no pierden opciones al cambiar de página.
 SELECT coalesce(jsonb_agg(p.nombre ORDER BY p.nombre),'[]'::jsonb)
 INTO v_catalogo_proyectos
 FROM (SELECT DISTINCT value->>'proyecto' AS nombre
       FROM jsonb_array_elements(v_planes)
       WHERE coalesce(value->>'proyecto','') <> '') p;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'codigo',l.codigo,'proyecto',l.proyecto) ORDER BY l.proyecto,l.codigo),'[]'::jsonb)
 INTO v_catalogo_lotes
 FROM (SELECT DISTINCT value->>'lote' AS codigo,value->>'proyecto' AS proyecto
       FROM jsonb_array_elements(v_planes)
       WHERE coalesce(value->>'lote','') <> '') l;

 SELECT coalesce(jsonb_agg(x.item ORDER BY x.ordinal),'[]'::jsonb) INTO v_filtrado
 FROM (SELECT value AS item, ordinality AS ordinal
       FROM jsonb_array_elements(CASE WHEN p_vista='PLANES' THEN v_planes ELSE v_cuotas END) WITH ORDINALITY
       WHERE (v_filtro='' OR lower(concat_ws(' ',value->>'codigoVenta',
          value->>'comprador',value->>'proyecto',value->>'lote',
          value->>'codigoPlan',value->>'estado',value->>'estadoPlan')) LIKE '%'||v_filtro||'%')
        AND (coalesce(p_proyecto,'')='' OR value->>'proyecto'=p_proyecto)
        AND (coalesce(p_lote,'')='' OR value->>'lote'=p_lote)
        AND (coalesce(p_estado,'')='' OR value->>'estadoFiltro'=p_estado)
        AND (p_tabla_desde IS NULL OR (value->>'fechaVenta')::date >= p_tabla_desde)
        AND (p_tabla_hasta IS NULL OR (value->>'fechaVenta')::date <= p_tabla_hasta)
       ) x;

 SELECT coalesce(jsonb_agg(x.item ORDER BY x.ordinal),'[]'::jsonb) INTO v_pagina_items
 FROM (SELECT value AS item,ordinality AS ordinal FROM jsonb_array_elements(v_filtrado) WITH ORDINALITY
       ORDER BY ordinality LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano) x;
 RETURN jsonb_build_object(
   'fechaCorte',to_char((now() AT TIME ZONE 'America/Lima')::date,'YYYY-MM-DD'),
   'desde',to_char(p_desde AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
   'hastaExclusivo',to_char(p_hasta_exclusivo AT TIME ZONE 'America/Lima','YYYY-MM-DD'),
   'fechaBase','FECHA_VENTA',
   'saldoBase','SALDO_ACTUAL',
   'vista',p_vista,'pagina',p_pagina,'tamano',p_tamano,
   'total',jsonb_array_length(v_filtrado),
   'paginas',ceil(jsonb_array_length(v_filtrado)::numeric/p_tamano)::integer,
   'items',v_pagina_items,
   'filtros',jsonb_build_object('proyectos',v_catalogo_proyectos,'lotes',v_catalogo_lotes),
   'resumen',jsonb_build_object(
     'planes',v_total_planes,'cuotasExigibles',v_total_cuotas,
     'capitalFinanciadoActivo',v_capital_total,
     'saldoCuotas',v_saldo_total,
     'inicialPorConciliar',v_inicial_conciliar,
     'montoVencido',v_monto_vencido,'montoProximo',v_monto_proximo)
 );
END;
$function$;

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
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id_venta),'[]'::jsonb)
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
     )||CASE WHEN pp.capital_apertura_prepago IS NOT NULL THEN jsonb_build_object('prepago',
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
        AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x
          WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)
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
          AND ( (ep.codigo='ACTIVO' AND pp.es_vigente) OR (ep.codigo='COMPLETADO' AND pp.id_plan_pago=(SELECT x.id_plan_pago FROM public.pag_planes_pago x WHERE x.id_venta=v_venta ORDER BY x.numero_version DESC,x.id_plan_pago DESC LIMIT 1)) )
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

CREATE OR REPLACE FUNCTION public.sp_fin_movimientos_backoffice_v1(p_actor bigint, p_busqueda text DEFAULT ''::text, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_items jsonb;
 v_total integer;
 v_confirmado numeric;
 v_registrado numeric;
 v_anulado numeric;
 v_aplicado numeric;
 v_no_imputado numeric;
 v_meses jsonb;
 v_filtro text:=lower(btrim(coalesce(p_busqueda,'')));
BEGIN
 IF p_actor IS NULL OR p_actor<=0
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|Requiere finance.view.'; END IF;
 IF length(v_filtro)>120 OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
   OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Filtros de movimientos invalidos.'; END IF;

 SELECT count(*)::integer,
   coalesce(sum(p.monto) FILTER(WHERE ep.codigo='CONFIRMADO'),0),
   coalesce(sum(p.monto) FILTER(WHERE ep.codigo='REGISTRADO'),0),
   coalesce(sum(p.monto) FILTER(WHERE ep.codigo='ANULADO'),0)
 INTO v_total,v_confirmado,v_registrado,v_anulado
 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 LEFT JOIN public.ven_ventas v ON v.id_venta=p.id_venta
 WHERE v_filtro='' OR lower(concat_ws(' ',p.codigo,p.numero_operacion,ep.codigo,v.codigo)) LIKE '%'||v_filtro||'%';

 SELECT coalesce(sum(a.monto_aplicado),0) INTO v_aplicado
 FROM public.pag_aplicaciones_pago a
 JOIN public.pag_pagos p ON p.id_pago=a.id_pago
 JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 WHERE a.activo AND ep.codigo='CONFIRMADO';
 SELECT v_aplicado+coalesce(sum(public.fn_sep_grupo_pago_aplicado_v1(p.id_pago)),0) INTO v_aplicado FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE ep.codigo='CONFIRMADO';

 -- Los pagos de separacion no generan por si mismos aplicaciones a cuotas.
 SELECT coalesce(sum(greatest(p.monto - coalesce(x.aplicado,0)-public.fn_sep_grupo_pago_aplicado_v1(p.id_pago),0)),0)
 INTO v_no_imputado
 FROM public.pag_pagos p
 JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago AND ep.codigo='CONFIRMADO'
 LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) AS aplicado
   FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo) x ON true
 WHERE p.id_plan_pago IS NOT NULL;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'idPago',r.id_pago,'codigo',r.codigo,'fechaOperacion',r.fecha_operacion,
   'fechaConfirmacion',r.fecha_confirmacion,'monto',r.monto,'estado',r.estado,
   'tipo',r.tipo,'venta',r.venta,'referencia',r.referencia,
   'comprobante',r.comprobante,'estadoVoucher',r.estado_voucher,
   'montoAplicado',r.aplicado
 )||CASE WHEN r.prepago IS NOT NULL THEN jsonb_build_object('prepago',r.prepago) ELSE '{}'::jsonb END ORDER BY r.fecha_operacion DESC,r.id_pago DESC),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT p.id_pago,p.codigo,p.fecha_operacion,p.fecha_confirmacion,p.monto,
     ep.codigo AS estado,
     CASE WHEN ex.id_pago IS NOT NULL THEN 'PREPAGO'
          WHEN p.id_reserva IS NOT NULL THEN 'SEPARACION'
          WHEN p.id_plan_pago IS NOT NULL THEN 'FINANCIAMIENTO'
          WHEN p.id_venta IS NOT NULL THEN 'VENTA'
          ELSE 'OTRO' END AS tipo,
     v.codigo AS venta,p.numero_operacion AS referencia,
     vo.codigo AS comprobante,ev.codigo AS estado_voucher,
     coalesce(ap.aplicado,0)+public.fn_sep_grupo_pago_aplicado_v1(p.id_pago) AS aplicado,
     CASE WHEN ex.id_pago IS NOT NULL THEN jsonb_build_object('capital',ex.capital_amortizado,'interesDevengado',ex.interes_devengado,'ahorroIntereses',ex.ahorro_intereses,'idSolicitud',ex.id_solicitud) END prepago
   FROM public.pag_pagos p
   JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
   LEFT JOIN public.ven_ventas v ON v.id_venta=p.id_venta
   LEFT JOIN sgi_finanzas_privado.pag_ejecuciones_prepago_v1 ex ON ex.id_pago=p.id_pago
   LEFT JOIN LATERAL (
     SELECT z.codigo,z.id_estado_voucher FROM public.pag_vouchers z
     WHERE z.id_pago=p.id_pago AND z.activo ORDER BY z.numero_version DESC,z.id_voucher DESC LIMIT 1
   ) vo ON true
   LEFT JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
   LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) AS aplicado
     FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo) ap ON true
   WHERE v_filtro='' OR lower(concat_ws(' ',p.codigo,p.numero_operacion,ep.codigo,v.codigo)) LIKE '%'||v_filtro||'%'
   ORDER BY p.fecha_operacion DESC,p.id_pago DESC
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) r;

 SELECT coalesce(jsonb_agg(jsonb_build_object('mes',to_char(g.mes,'MM/YYYY'),
    'confirmado',coalesce(m.monto,0)) ORDER BY g.mes),'[]'::jsonb)
 INTO v_meses
 FROM generate_series(date_trunc('month',now())-interval '5 months',
                      date_trunc('month',now()),interval '1 month') g(mes)
 LEFT JOIN LATERAL (
    SELECT sum(p.monto) AS monto FROM public.pag_pagos p
    JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
    WHERE ep.codigo='CONFIRMADO' AND p.fecha_confirmacion>=g.mes
      AND p.fecha_confirmacion<g.mes+interval '1 month'
 ) m ON true;
 RETURN jsonb_build_object(
   'pagina',p_pagina,'tamano',p_tamano,'total',v_total,
   'paginas',ceil(v_total::numeric/p_tamano)::integer,'items',v_items,
   'resumen',jsonb_build_object('confirmado',v_confirmado,
     'registrado',v_registrado,'anulado',v_anulado,
     'aplicado',v_aplicado,'confirmadoSinImputarFinanciamiento',v_no_imputado),
   'meses',v_meses);
END;
$function$;
COMMIT;
