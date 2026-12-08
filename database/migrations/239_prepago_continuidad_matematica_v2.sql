-- 239: motor de escenarios sucesivos, sin escrituras monetarias.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(p_capital numeric, p_abono numeric, p_tasa_anual numeric, p_cuota numeric, p_inicio date, p_inicio_periodo_original date, p_corte date, p_fechas date[], p_interes_original numeric, p_modalidad text)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'pg_catalog', 'sgi_finanzas_privado'
AS $function$
DECLARE
 n integer:=coalesce(cardinality(p_fechas),0); i integer;
 tasa numeric; fraccion numeric; factor numeric; descuento numeric:=1; suma numeric:=0;
 devengo numeric; nuevo numeric; saldo numeric; base numeric; interes numeric;
 capital numeric; total_interes numeric:=0; items jsonb:='[]'::jsonb;
BEGIN
 IF p_capital IS NULL OR p_abono IS NULL OR p_tasa_anual IS NULL OR p_cuota IS NULL
 OR p_interes_original IS NULL OR p_inicio IS NULL OR p_inicio_periodo_original IS NULL OR p_corte IS NULL OR p_modalidad IS NULL
 OR p_capital::text IN ('NaN','Infinity','-Infinity') OR p_abono::text IN ('NaN','Infinity','-Infinity')
 OR p_tasa_anual::text IN ('NaN','Infinity','-Infinity') OR p_cuota::text IN ('NaN','Infinity','-Infinity')
 OR p_interes_original::text IN ('NaN','Infinity','-Infinity')
 OR p_capital<=0 OR p_capital>=1000000000000 OR p_capital<>round(p_capital,2)
 OR p_abono<=0 OR p_abono>p_capital OR p_abono<>round(p_abono,2)
 OR p_tasa_anual<0 OR p_tasa_anual>1000 OR p_cuota<=0 OR p_cuota<>round(p_cuota,2)
 OR p_interes_original<0 OR p_interes_original<>round(p_interes_original,2)
 OR n NOT BETWEEN 1 AND 36 OR array_ndims(p_fechas)<>1 OR array_lower(p_fechas,1)<>1
 OR p_modalidad NOT IN ('REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL')
 OR (p_modalidad='LIQUIDACION_TOTAL')<>(p_abono=p_capital)
 OR NOT isfinite(p_inicio) OR NOT isfinite(p_inicio_periodo_original) OR p_inicio_periodo_original>p_inicio OR NOT isfinite(p_corte)
 OR p_corte<p_inicio OR p_fechas[1] IS NULL OR p_corte>=p_fechas[1]
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Base o fecha de proyeccion invalida.'; END IF;
 FOR i IN 1..n LOOP
   IF p_fechas[i] IS NULL OR NOT isfinite(p_fechas[i])
      OR (i>1 AND p_fechas[i]<=p_fechas[i-1])
   THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Vencimientos invalidos.'; END IF;
 END LOOP;
 tasa:=p_tasa_anual/1200;
 fraccion:=(p_fechas[1]-p_corte)::numeric/(p_fechas[1]-p_inicio_periodo_original);
 devengo:=round(p_capital*p_tasa_anual*(p_corte-p_inicio)/(1200::numeric*(p_fechas[1]-p_inicio_periodo_original)),2);
 nuevo:=p_capital-p_abono; saldo:=nuevo;
 IF nuevo=0 THEN base:=0;
 ELSIF p_modalidad='REDUCIR_CUOTA' THEN
   -- Anualidad con primer periodo fraccionario y siguientes periodos completos.
   FOR i IN 1..n LOOP
     factor:=1+tasa*CASE WHEN i=1 THEN fraccion ELSE 1 END;
     descuento:=descuento/factor; suma:=suma+descuento;
   END LOOP;
   base:=round(nuevo/suma,2);
 ELSE base:=p_cuota;
 END IF;
 IF nuevo>0 THEN
   FOR i IN 1..n LOOP
     -- Redondear una sola vez; no aproximar la tasa nominal a seis decimales.
     interes:=CASE WHEN i=1 THEN round(saldo*p_tasa_anual*(p_fechas[1]-p_corte)
                 /(1200::numeric*(p_fechas[1]-p_inicio_periodo_original)),2)
                 ELSE round(saldo*p_tasa_anual/1200,2) END;
     IF i=n THEN
       IF p_modalidad='REDUCIR_PLAZO' AND saldo+interes>base+0.01*n
       THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Cuota insuficiente.'; END IF;
       capital:=saldo;
     ELSIF p_modalidad='REDUCIR_PLAZO' THEN capital:=least(saldo,base-interes);
     ELSE capital:=least(base-interes,saldo-0.01*(n-i));
     END IF;
     IF capital<=0 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|No se puede amortizar con cuotas positivas.'; END IF;
     saldo:=saldo-capital; total_interes:=total_interes+interes;
     items:=items||jsonb_build_array(jsonb_build_object('numero',i,'vencimiento',p_fechas[i],
       'capital',capital,'interes',interes,'importe',capital+interes,'saldo',saldo));
     EXIT WHEN saldo=0;
   END LOOP;
 END IF;
 IF saldo<>0 OR devengo+total_interes>p_interes_original
 THEN RAISE EXCEPTION 'PREPAGO_CONCILIACION|Proyeccion no comparable con el cronograma original.'; END IF;
 RETURN jsonb_build_object('fechaCorte',p_corte,'capitalAntes',p_capital,
    'capitalExtraordinario',p_abono,'capitalDespues',nuevo,'interesDevengado',devengo,
    'montoReferencialDeposito',p_abono+devengo,'cuotaReferencia',base,
    'interesFuturoOriginal',p_interes_original-devengo,'interesFuturoNuevo',total_interes,
    'ahorroEstimado',p_interes_original-devengo-total_interes,'cuotas',items,
    'cantidadCuotas',jsonb_array_length(items),'totalFuturo',nuevo+total_interes,
    'vinculante',false,'metodo','PRORRATA_DIAS_PERIODO_V2',
    'inicioPeriodoOriginal',p_inicio_periodo_original,'inicioSaldo',p_inicio,'primerVencimientoOriginal',p_fechas[1],
    'tasaNominalAnualPct',p_tasa_anual);
END;
$function$;
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(
 p_anterior jsonb,p_cuotas_pagadas integer,p_abono numeric,p_corte date,p_modalidad text)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog,sgi_finanzas_privado AS $$
DECLARE n integer; inicio date; origen date; fechas date[]; capital numeric; interes numeric;
 referencia numeric; tasa numeric; b jsonb; ahorro_anterior numeric;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(p_anterior);
 n:=jsonb_array_length(p_anterior->'cuotas');
 IF p_anterior->>'metodo' IS DISTINCT FROM 'PRORRATA_DIAS_PERIODO_V2'
 OR p_cuotas_pagadas IS NULL OR p_cuotas_pagadas<0 OR p_cuotas_pagadas>=n
 OR p_corte IS NULL OR NOT isfinite(p_corte)
 OR NOT (p_anterior ?& ARRAY['inicioPeriodoOriginal','inicioSaldo','primerVencimientoOriginal','tasaNominalAnualPct','cuotaReferencia'])
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Escenario previo o cuotas pagadas invalidos.'; END IF;
 tasa:=(p_anterior->>'tasaNominalAnualPct')::numeric;
 IF tasa IS NULL OR tasa<0 OR tasa>1000 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Tasa invalida.'; END IF;
 inicio:=CASE WHEN p_cuotas_pagadas=0 THEN (p_anterior->>'fechaCorte')::date
 ELSE (p_anterior->'cuotas'->(p_cuotas_pagadas-1)->>'vencimiento')::date END;
 origen:=CASE WHEN p_cuotas_pagadas=0 THEN (p_anterior->>'inicioPeriodoOriginal')::date ELSE inicio END;
 SELECT array_agg((q->>'vencimiento')::date ORDER BY ord),sum((q->>'capital')::numeric),
 sum((q->>'interes')::numeric) INTO fechas,capital,interes
 FROM jsonb_array_elements(p_anterior->'cuotas') WITH ORDINALITY x(q,ord) WHERE ord>p_cuotas_pagadas;
 referencia:=(p_anterior->'cuotas'->p_cuotas_pagadas->>'importe')::numeric;
 IF p_cuotas_pagadas=0 AND fechas[1] IS DISTINCT FROM (p_anterior->>'primerVencimientoOriginal')::date
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Periodo de origen inconsistente.'; END IF;
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(capital,p_abono,tasa,referencia,inicio,origen,p_corte,fechas,interes,p_modalidad);
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 ahorro_anterior:=coalesce((p_anterior->>'ahorroAcumuladoEscenario')::numeric,(p_anterior->>'ahorroEstimado')::numeric);
 RETURN b||jsonb_build_object('ahorroAcumuladoEscenario',ahorro_anterior+(b->>'ahorroEstimado')::numeric,
 'cuotasPagadasEntreEscenarios',p_cuotas_pagadas,'escenarioHipotetico',true);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(numeric,numeric,numeric,numeric,date,date,date,date[],numeric,text),
 sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(jsonb,integer,numeric,date,text)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
