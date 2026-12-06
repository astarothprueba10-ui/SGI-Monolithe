DO $$
DECLARE a jsonb; b jsonb; c jsonb; f date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[];
 r text;
BEGIN
 -- 12000 a 12% anual: primer abono 2000 el dia 11; otro 2000 el dia 21.
 a:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(12000,2000,12,3100,'2027-01-01','2027-01-01','2027-01-11',f,300,'REDUCIR_PLAZO');
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(a);
 b:=sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(a,0,2000,'2027-01-21','REDUCIR_PLAZO');
 IF (b->>'capitalAntes')::numeric<>10000 OR (b->>'capitalDespues')::numeric<>8000
 OR (b->>'interesDevengado')::numeric<>32.26 OR (b->'cuotas'->0->>'interes')::numeric<>28.39
 OR (b->>'ahorroAcumuladoEscenario')::numeric<>(a->>'ahorroEstimado')::numeric+(b->>'ahorroEstimado')::numeric
 THEN RAISE EXCEPTION 'Continuidad intraperiodo incorrecta'; END IF;
 -- Tras primera cuota completa, el periodo siguiente comienza en su vencimiento.
 c:=sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(b,1,1000,'2027-02-11','REDUCIR_CUOTA');
 IF (c->>'capitalAntes')::numeric<>(b->'cuotas'->0->>'saldo')::numeric
 OR c->>'inicioPeriodoOriginal' IS DISTINCT FROM '2027-02-01' OR (c->>'cantidadCuotas')::int<>2
 THEN RAISE EXCEPTION 'Continuidad tras cuota incorrecta'; END IF;
 c:=sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(c,0,(c->>'capitalDespues')::numeric,'2027-02-15','LIQUIDACION_TOTAL');
 IF (c->>'capitalDespues')::numeric<>0 OR jsonb_array_length(c->'cuotas')<>0
 THEN RAISE EXCEPTION 'Liquidacion sucesiva incorrecta'; END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(a,0,1000,'2027-01-10','REDUCIR_PLAZO');
 RAISE EXCEPTION 'Fecha anterior aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DATOS_INVALIDOS|%' THEN RAISE; END IF; END;
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
 IF has_function_privilege(r,'sgi_finanzas_privado.fn_prepago_continuar_proyeccion_v1(jsonb,integer,numeric,date,text)','EXECUTE')
 THEN RAISE EXCEPTION 'Acceso directo indebido'; END IF;
 END LOOP;
END $$;
SELECT '239: dos prepagos intraperiodo, cuota intermedia, liquidacion y permisos aprobados' resultado;
