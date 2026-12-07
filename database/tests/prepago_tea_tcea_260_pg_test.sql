DO $$ DECLARE b jsonb; r jsonb; fechas date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[]; modo text; t numeric;
BEGIN
 FOREACH modo IN ARRAY ARRAY['REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL'] LOOP
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(12000,CASE WHEN modo='LIQUIDACION_TOTAL' THEN 12000 ELSE 2000 END,12,3100,'2027-01-01','2027-01-01','2027-01-11',fechas,300,modo);
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 IF (b->>'interesDevengado')::numeric<>round(12000*(power(1.01::numeric,10::numeric/31)-1),2) OR b->>'metodo'<>'TASA_EFECTIVA_PERIODO_V3' THEN RAISE EXCEPTION 'Devengo efectivo incorrecto'; END IF;
 END LOOP;
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(12000,2000,12,3100,'2027-01-01','2027-01-01','2027-01-11',fechas,300,'REDUCIR_CUOTA');
 r:=sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(b,0,1000,'2027-01-20','REDUCIR_CUOTA');
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(r);
 IF (r->>'capitalDespues')::numeric<>9000 OR r->>'metodo'<>'TASA_EFECTIVA_PERIODO_V3' THEN RAISE EXCEPTION 'Continuidad TEA incorrecta'; END IF;
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_tea_v3(12000,2000,0,3000,'2027-01-01','2027-01-01','2027-01-11',fechas,0,'REDUCIR_CUOTA');
 IF (b->>'interesDevengado')::numeric<>0 OR (b->>'interesFuturoNuevo')::numeric<>0 THEN RAISE EXCEPTION 'Tasa cero incorrecta'; END IF;
 t:=sgi_finanzas_privado.fn_fin_tcea_flujos_v1(1000,'2027-01-01',ARRAY['2027-01-31']::date[],ARRAY[1010]::numeric[]);
 IF abs(t-12.68250301)>0.000001 THEN RAISE EXCEPTION 'TCEA incorrecta %',t; END IF;
 IF sgi_finanzas_privado.fn_fin_tcea_flujos_v1(1000,'2027-01-01',ARRAY['2027-01-31']::date[],ARRAY[1000]::numeric[])<>0 THEN RAISE EXCEPTION 'TCEA tasa cero'; END IF;
 IF sgi_finanzas_privado.fn_fin_tcea_flujos_v1(1000,'2027-01-01',ARRAY['2027-01-01']::date[],ARRAY[1000]::numeric[]) IS NOT NULL THEN RAISE EXCEPTION 'Fechas invalidas'; END IF;
END $$;