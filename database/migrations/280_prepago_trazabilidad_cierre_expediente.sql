-- 280: trazabilidad del cierre y plazo original. Solo lectura; no altera cronogramas ni pagos.
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_resumen_versionado_v1(p_venta bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE p public.pag_planes_pago%ROWTYPE; estado text;
 inicial numeric; por_imputar numeric; extraordinario numeric; devengo numeric;
 cuotas jsonb; historial jsonb; saldo numeric; vencido numeric; parcial boolean;
 saldo_capital numeric; intereses numeric; ahorro numeric;
 cierre jsonb; operaciones_extra jsonb; plazo_original integer; reserva_confirmada numeric; monto_liquidacion numeric; codigo_liquidacion text; cantidad_liquidaciones integer; corte date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 SELECT * INTO p FROM public.pag_planes_pago WHERE id_venta=p_venta AND es_vigente;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Venta sin plan vigente.'; END IF;
 SELECT codigo INTO estado FROM public.cfg_estados_plan_pago WHERE id_estado_plan_pago=p.id_estado_plan_pago;
 -- La inicial y los prepagos pertenecen a toda la venta, no exclusivamente al plan actual.
 SELECT coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='INICIAL' AND a.id_cuota IS NULL),0),
 coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='AMORTIZACION_CAPITAL'),0),
 coalesce(sum(a.monto_aplicado) FILTER(WHERE t.codigo='INTERES_DEVENGADO'),0)
 INTO inicial,extraordinario,devengo
 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
 JOIN public.pag_pagos pg ON pg.id_pago=a.id_pago AND pg.id_plan_pago=a.id_plan_pago
 JOIN public.cfg_estados_pago e ON e.id_estado_pago=pg.id_estado_pago AND e.codigo='CONFIRMADO'
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_pago AND pp.id_venta=pg.id_venta
 WHERE pg.id_venta=p_venta AND a.activo;
 SELECT coalesce(sum(greatest(0,pg.monto-coalesce(ap.total,0))),0) INTO por_imputar
 FROM public.pag_pagos pg JOIN public.cfg_estados_pago e USING(id_estado_pago)
 LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) total FROM public.pag_aplicaciones_pago a
 WHERE a.id_pago=pg.id_pago AND a.activo) ap ON true
 WHERE pg.id_venta=p_venta AND pg.id_plan_pago IS NOT NULL AND e.codigo='CONFIRMADO';
 -- El saldo contable bruto de una cuota sustituida NO significa pago; el saldo exigible es cero.
 WITH datos AS (
 SELECT c.id_cuota,c.numero_cuota,c.fecha_vencimiento,c.monto_capital,c.monto_interes,c.monto_cuota,
 ec.codigo estado_cuota,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) bruto
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
 WHERE c.id_plan_pago=p.id_plan_pago
 ), oblig AS (
 SELECT d.*,CASE WHEN estado IN ('ACTIVO','COMPLETADO') AND d.estado_cuota NOT IN ('ANULADA','SUSTITUIDA')
 THEN d.bruto ELSE 0 END exigible FROM datos d
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('idCuota',id_cuota,'numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(id_cuota),'vencimiento',fecha_vencimiento,
 'capital',monto_capital,'interes',monto_interes,'importe',monto_cuota,'estadoRegistrado',estado_cuota,
 'abonadoConfirmado',monto_cuota-bruto,'saldoBruto',bruto,'saldoExigible',exigible) ORDER BY numero_cuota),'[]'::jsonb),
 coalesce(sum(exigible),0),coalesce(sum(exigible) FILTER(WHERE fecha_vencimiento<corte),0),
 coalesce(bool_or(exigible>0 AND exigible<monto_cuota),false),
 coalesce(sum(monto_capital) FILTER(WHERE exigible=monto_cuota AND exigible>0),0),
 coalesce(sum(monto_interes) FILTER(WHERE exigible=monto_cuota AND exigible>0),0)
 INTO cuotas,saldo,vencido,parcial,saldo_capital,intereses FROM oblig;
 -- Sin regla aprobada para descomponer pagos parciales no inventar capital/interes.
 IF parcial OR estado NOT IN ('ACTIVO','COMPLETADO') THEN saldo_capital:=NULL; intereses:=NULL; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('idPlan',pp.id_plan_pago,'version',pp.numero_version,
 'vigente',pp.es_vigente,'estado',ep.codigo,'capitalContractual',pp.capital_financiado,
 'capitalApertura',coalesce(pp.capital_apertura_prepago,pp.capital_financiado),
 'interesPlan',pp.monto_interes_total,'totalPlan',pp.monto_total_financiado,'fechaCierre',pp.fecha_cierre,
 'motivoCierre',pp.motivo_cierre,'fechaAplicacion',CASE WHEN pp.numero_version=1 THEN NULL ELSE (SELECT (e.creado_en AT TIME ZONE 'America/Lima')::date FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e WHERE e.id_plan_nuevo=pp.id_plan_pago ORDER BY e.creado_en DESC LIMIT 1) END,
 'cuotas',coalesce((SELECT jsonb_agg(jsonb_build_object('numero',sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota),'vencimiento',c.fecha_vencimiento,'capital',c.monto_capital,'interes',c.monto_interes,'importe',c.monto_cuota,'estadoRegistrado',ec.codigo,'abonadoConfirmado',c.monto_cuota-public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)) ORDER BY c.numero_cuota)
 FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE c.id_plan_pago=pp.id_plan_pago),'[]'::jsonb)) ORDER BY pp.numero_version),'[]'::jsonb)
 INTO historial FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
 WHERE pp.id_venta=p_venta;
 SELECT coalesce(sum(e.ahorro_intereses),0) INTO ahorro
 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e
 JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
 JOIN public.pag_pagos pg ON pg.id_pago=e.id_pago
 JOIN public.cfg_estados_pago st ON st.id_estado_pago=pg.id_estado_pago AND st.codigo='CONFIRMADO'
 WHERE a.id_venta=p_venta AND a.estado='APLICADA';
 -- Proyeccion de cierre: no modifica cuotas historicas ni crea aplicaciones ficticias.
 -- Solo la ejecucion total aplicada, con pago confirmado y sin deuda, permite llamar LIQUIDADA a una cuota.
 IF estado='COMPLETADO' AND saldo=0 AND saldo_capital=0 AND intereses=0 AND por_imputar=0 AND inicial>=p.monto_inicial THEN
   SELECT count(*)::integer,coalesce(sum(e.capital_amortizado),0),max(sgi_finanzas_privado.fn_codigo_fin_v1('PAG','PRE',pg.id_pago,pg.fecha_creacion))
   INTO cantidad_liquidaciones,monto_liquidacion,codigo_liquidacion
   FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e
   JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
   JOIN public.pag_pagos pg ON pg.id_pago=e.id_pago AND pg.id_venta=p_venta AND pg.id_plan_pago=p.id_plan_pago
   JOIN public.cfg_estados_pago st ON st.id_estado_pago=pg.id_estado_pago AND st.codigo='CONFIRMADO'
   WHERE a.id_venta=p_venta AND a.estado='APLICADA' AND a.modalidad='LIQUIDACION_TOTAL'
     AND e.id_plan_anterior=p.id_plan_pago AND e.id_plan_nuevo IS NULL
     AND e.capital_despues=0 AND e.interes_devengado=0 AND e.ingreso=e.capital_amortizado
     AND e.capital_amortizado=(SELECT coalesce(sum(ap.monto_aplicado),0)
       FROM public.pag_aplicaciones_pago ap JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
       WHERE ap.id_pago=e.id_pago AND ap.id_plan_pago=p.id_plan_pago AND ap.activo AND ap.id_cuota IS NULL AND t.codigo='AMORTIZACION_CAPITAL');
   IF cantidad_liquidaciones=1 AND monto_liquidacion>0 THEN
     WITH RECURSIVE cadena AS (
       SELECT p.id_plan_pago AS id_plan,ARRAY[p.id_plan_pago] visitados
       UNION ALL
       SELECT v.id_plan_anterior,c.visitados||v.id_plan_anterior
       FROM cadena c JOIN sgi_finanzas_privado.pag_versiones_prepago_v1 v ON v.id_plan_nuevo=c.id_plan AND v.id_venta=p_venta
       WHERE NOT v.id_plan_anterior=ANY(c.visitados)
     ), base AS (
       SELECT c.*,ec.codigo registrado,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) bruto,
         sgi_finanzas_privado.fn_prepago_numero_contractual_v1(c.id_cuota) numero
       FROM public.pag_cuotas c JOIN public.cfg_estados_cuota ec USING(id_estado_cuota)
       JOIN public.pag_planes_pago pp USING(id_plan_pago)
       WHERE pp.id_venta=p_venta AND c.id_plan_pago IN (SELECT id_plan FROM cadena)
     ), filas AS (
       SELECT b.*,CASE WHEN b.id_plan_pago=p.id_plan_pago AND b.registrado='SUSTITUIDA' AND b.bruto=b.monto_cuota THEN 'LIQUIDADA'
         WHEN b.registrado NOT IN ('SUSTITUIDA','ANULADA') AND b.bruto=0 THEN 'PAGADA' END calculado
       FROM base b WHERE b.id_plan_pago=p.id_plan_pago OR (b.registrado NOT IN ('SUSTITUIDA','ANULADA') AND b.bruto=0)
     ), tot AS (
       SELECT count(*) cantidad,count(DISTINCT numero) distintos,
         count(*) FILTER(WHERE calculado='PAGADA') pagadas,
         count(*) FILTER(WHERE calculado='LIQUIDADA') liquidadas,
         count(*) FILTER(WHERE calculado IS NULL) inconsistentes,
         coalesce(sum(monto_capital) FILTER(WHERE calculado='LIQUIDADA'),0) capital_liquidado,
         coalesce(sum(monto_cuota) FILTER(WHERE calculado='PAGADA'),0) aplicado,
         coalesce(sum(monto_interes) FILTER(WHERE calculado='PAGADA'),0) interes_pagado,
         coalesce(sum(monto_capital),0) capital_filas,
         jsonb_agg(jsonb_build_object('idCuota',id_cuota,'numero',numero,'fechaVencimiento',fecha_vencimiento,
           'capital',monto_capital,'interes',CASE WHEN calculado='LIQUIDADA' THEN 0 ELSE monto_interes END,
           'montoCuota',CASE WHEN calculado='LIQUIDADA' THEN monto_capital ELSE monto_cuota END,
           'abonadoConfirmado',CASE WHEN calculado='PAGADA' THEN monto_cuota ELSE 0 END,
           'saldoCuota',0,'estadoCalculado',calculado,'estadoRegistrado',registrado,
           'estadoDifiereRegistro',false,'cuotaAtrasada',false,'diasMora',0,'proxima7Dias',false,'enRevision',false)
           ORDER BY numero,id_cuota) cuotas
       FROM filas
     )
     SELECT jsonb_build_object('cantidadCuotas',cantidad,'cuotasPagadas',pagadas,'cuotasLiquidadas',liquidadas,
       'aplicadoCuotas',aplicado,'amortizacionConfirmada',extraordinario-monto_liquidacion,
       'liquidacionConfirmada',monto_liquidacion,'codigoPagoLiquidacion',codigo_liquidacion,
       'interesesPagados',interes_pagado+devengo,'totalFinanciamiento',aplicado+extraordinario+devengo,
       'ahorroIntereses',ahorro,'cuotas',tot.cuotas)
     INTO cierre FROM tot
     WHERE cantidad=distintos AND inconsistentes=0 AND liquidadas>0 AND capital_liquidado=monto_liquidacion
       AND extraordinario>=monto_liquidacion AND capital_filas+extraordinario-monto_liquidacion=p.capital_financiado;
   END IF;
 END IF;
 -- Extender la lectura con el plazo original y el detalle de ingresos extraordinarios.
 SELECT pp.numero_cuotas INTO plazo_original FROM public.pag_planes_pago pp
 WHERE pp.id_venta=p_venta AND pp.numero_version=1 ORDER BY pp.id_plan_pago LIMIT 1;
 SELECT least(p.monto_reserva_aplicada,greatest(0,CASE WHEN v.id_reserva IS NULL THEN 0
   ELSE coalesce(public.fn_sep_credito_venta_confirmado_v1(v.id_venta,v.id_reserva),0) END))
 INTO reserva_confirmada FROM public.ven_ventas v WHERE v.id_venta=p_venta;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'codigoPago',sgi_finanzas_privado.fn_codigo_fin_v1('PAG','PRE',pg.id_pago,pg.fecha_creacion),
   'modalidad',a.modalidad,'fecha',e.fecha_efectiva,'capital',e.capital_amortizado,
   'interes',e.interes_devengado,'importe',e.ingreso)
   ORDER BY e.fecha_efectiva,e.creado_en,e.id_pago),'[]'::jsonb)
 INTO operaciones_extra
 FROM sgi_finanzas_privado.pag_ejecuciones_prepago_v1 e
 JOIN sgi_finanzas_privado.pag_solicitudes_prepago_v1 a USING(id_solicitud)
 JOIN public.pag_pagos pg ON pg.id_pago=e.id_pago AND pg.id_venta=p_venta AND pg.id_plan_pago=e.id_plan_anterior
 JOIN public.cfg_estados_pago st ON st.id_estado_pago=pg.id_estado_pago AND st.codigo='CONFIRMADO'
 WHERE a.id_venta=p_venta AND a.estado='APLICADA'
   AND e.ingreso=e.capital_amortizado+e.interes_devengado
   AND e.capital_amortizado=(SELECT coalesce(sum(ap.monto_aplicado),0) FROM public.pag_aplicaciones_pago ap
      JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
      WHERE ap.id_pago=e.id_pago AND ap.id_plan_pago=e.id_plan_anterior AND ap.activo AND ap.id_cuota IS NULL AND t.codigo='AMORTIZACION_CAPITAL')
   AND e.interes_devengado=(SELECT coalesce(sum(ap.monto_aplicado),0) FROM public.pag_aplicaciones_pago ap
      JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
      WHERE ap.id_pago=e.id_pago AND ap.id_plan_pago=e.id_plan_anterior AND ap.activo AND ap.id_cuota IS NULL AND t.codigo='INTERES_DEVENGADO');
 IF cierre IS NOT NULL THEN
   cierre:=cierre||jsonb_build_object('plazoOriginal',plazo_original,'capitalOriginal',p.capital_financiado,
      'inicialConfirmada',inicial,'reservaConfirmada',reserva_confirmada,
      'totalPropiedad',(cierre->>'totalFinanciamiento')::numeric+inicial+reserva_confirmada,
      'operacionesExtraordinarias',operaciones_extra,
      'trazabilidadCompleta',(
        SELECT coalesce(sum((x->>'capital')::numeric),0)=extraordinario
           AND coalesce(sum((x->>'interes')::numeric),0)=devengo
           AND count(*)=count(DISTINCT x->>'codigoPago')
        FROM jsonb_array_elements(operaciones_extra) x));
 END IF;
 RETURN jsonb_build_object('plazoOriginal',plazo_original,'operacionesExtraordinarias',operaciones_extra,'reservaConfirmada',reserva_confirmada,'cierreLiquidacion',cierre,'idVenta',p_venta,'idPlan',p.id_plan_pago,'estadoPlan',estado,'version',p.numero_version,
 'capitalContractual',p.capital_financiado,'capitalApertura',coalesce(p.capital_apertura_prepago,p.capital_financiado),
 'capitalPendiente',saldo_capital,'interesesPendientes',intereses,'saldoExigible',saldo,'saldoVencido',vencido,
 'inicialPactada',p.monto_inicial,'inicialConfirmadaHistorica',inicial,
 'inicialPorConciliar',greatest(0,p.monto_inicial-inicial),'reservaAplicada',p.monto_reserva_aplicada,
 'pagosConfirmadosSinAplicar',por_imputar,'capitalExtraordinarioConfirmado',extraordinario,
 'interesDevengadoConfirmado',devengo,'ahorroIntereses',ahorro,'cuotasParciales',parcial,
 'cuotas',cuotas,'versiones',historial,'fechaCorte',corte);
END $function$;
