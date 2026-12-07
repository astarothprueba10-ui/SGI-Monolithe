DO $$ DECLARE r jsonb; b jsonb; d numeric; fechas date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[]; BEGIN
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(12000,12000,12,3100,'2027-01-01','2027-01-01','2027-01-11',fechas,300,'LIQUIDACION_TOTAL');
 d:=(r->>'interesDevengado')::numeric;
 b:=sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,'LIQUIDACION_TOTAL');
 IF d<=0 OR (b->>'interesDevengadoCondonado')::numeric<>d OR (b->>'interesDevengado')::numeric<>0 OR (b->>'montoReferencialDeposito')::numeric<>12000 OR (b->>'ahorroTotalIntereses')::numeric<>300 OR (b->>'cantidadCuotas')::int<>0 THEN RAISE EXCEPTION 'Liquidacion incorrecta %',b; END IF;
 IF b IS DISTINCT FROM sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(b,'LIQUIDACION_TOTAL') THEN RAISE EXCEPTION 'Condonacion duplicada'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(12000,2000,12,3100,'2027-01-01','2027-01-01','2027-01-11',fechas,300,'REDUCIR_CUOTA');
 IF r IS DISTINCT FROM sgi_finanzas_privado.fn_prepago_liquidacion_capital_v1(r,'REDUCIR_CUOTA') THEN RAISE EXCEPTION 'Modifico amortizacion parcial'; END IF;
END $$;