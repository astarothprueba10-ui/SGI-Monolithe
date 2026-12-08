DO $$ DECLARE r jsonb; b jsonb; d numeric; fechas date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[]; BEGIN
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(12000,12000,12,3100,'2027-01-01','2027-01-01','2027-01-11',fechas,300,'LIQUIDACION_TOTAL');
 d:=(r->>'interesDevengado')::numeric;
 b:=sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,'LIQUIDACION_TOTAL');
 IF d<=0 OR (b->>'interesDevengadoCondonado')::numeric<>d OR (b->>'interesDevengado')::numeric<>0 OR (b->>'montoReferencialDeposito')::numeric<>12000 OR (b->>'ahorroTotalIntereses')::numeric<>300 OR (b->>'cantidadCuotas')::int<>0 THEN RAISE EXCEPTION 'Liquidacion incorrecta %',b; END IF;
 IF b IS DISTINCT FROM sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(b,'LIQUIDACION_TOTAL') THEN RAISE EXCEPTION 'Condonacion duplicada'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(12000,2000,12,3100,'2027-01-01','2027-01-01','2027-01-11',fechas,300,'REDUCIR_CUOTA');
 IF r IS DISTINCT FROM sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,'REDUCIR_CUOTA') THEN RAISE EXCEPTION 'Modifico amortizacion parcial'; END IF;
END $$;

-- Adelantos confirmados: seis cuotas cubiertas hasta mayo, fecha efectiva diciembre.
DO $$ DECLARE r jsonb; b jsonb; segunda jsonb; origen date; fechas date[]:=ARRAY['2027-06-14','2027-07-14','2027-08-14','2027-09-14','2027-10-14','2027-11-14']::date[]; tea boolean; modo text; cuotas jsonb; BEGIN
 FOREACH tea IN ARRAY ARRAY[false,true] LOOP
  FOREACH modo IN ARRAY ARRAY['REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL'] LOOP
   r:=sgi_finanzas_privado.fn_prepago_proyectar_periodo_cubierto_v1(12811.12,CASE WHEN modo='LIQUIDACION_TOTAL' THEN 12811.12 ELSE 2197.90 END,10,2197.90,'2027-05-14','2027-05-14','2026-12-07',fechas,376.23,modo,tea);
   IF r->>'fechaCorte'<>'2026-12-07' OR r->>'fechaPeriodoCubierto'<>'2027-05-14' OR (r->>'interesDevengado')::numeric<>0 THEN RAISE EXCEPTION 'Fecha o devengo incorrectos %',r; END IF;
   IF modo='LIQUIDACION_TOTAL' THEN
    b:=sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,modo);
    IF (b->>'montoReferencialDeposito')::numeric<>12811.12 OR (b->>'ahorroTotalIntereses')::numeric<>376.23 OR (b->>'cantidadCuotas')::int<>0 THEN RAISE EXCEPTION 'Liquidacion adelantada incorrecta %',b; END IF;
   ELSE
    SELECT jsonb_agg(q-'saldo' ORDER BY ord) INTO cuotas FROM jsonb_array_elements(r->'cuotas') WITH ORDINALITY x(q,ord);
    origen:=sgi_finanzas_privado.fn_prepago_validar_origen_v1(r,(r->>'capitalDespues')::numeric,'2026-12-07',10,(r->>'interesFuturoNuevo')::numeric,cuotas);
    IF origen<>'2027-05-14'::date THEN RAISE EXCEPTION 'Origen perdido'; END IF;
    segunda:=sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(r,0,1000,'2026-12-08','REDUCIR_CUOTA');
    IF segunda->>'fechaCorte'<>'2026-12-08' OR segunda->>'fechaPeriodoCubierto'<>'2027-05-14' OR (segunda->>'interesDevengado')::numeric<>0 OR (segunda->>'capitalDespues')::numeric<>9613.22 THEN RAISE EXCEPTION 'Segunda amortizacion inconsistente %',segunda; END IF;
   END IF;
  END LOOP;
 END LOOP;
END $$;
