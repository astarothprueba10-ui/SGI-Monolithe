-- Ejecutar como propietario. No escribe datos.
DO $$
DECLARE r jsonb; s jsonb; f date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[];
 v_rol text; v_cap numeric; v_interes numeric;
BEGIN
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(1000,500,0,250,'2027-01-01','2027-01-16',f,0,'REDUCIR_PLAZO');
 IF (r->>'cantidadCuotas')::int<>2 OR (r->>'montoReferencialDeposito')::numeric<>500 OR (r->>'capitalDespues')::numeric<>500
 THEN RAISE EXCEPTION 'Tasa cero/plazo incorrecto'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(1000,500,0,250,'2027-01-01','2027-01-16',f,0,'REDUCIR_CUOTA');
 IF (r->>'cantidadCuotas')::int<>4 OR (r->>'cuotaReferencia')::numeric<>125
 THEN RAISE EXCEPTION 'Tasa cero/cuota incorrecta'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(25000,25000,10,2197.90,'2027-01-01','2027-01-16',f,1374.75,'LIQUIDACION_TOTAL');
 IF (r->>'interesDevengado')::numeric<>100.81 OR (r->>'montoReferencialDeposito')::numeric<>25100.81
 OR (r->>'ahorroEstimado')::numeric<>1273.94 OR (r->>'cantidadCuotas')::int<>0
 THEN RAISE EXCEPTION 'Liquidacion incorrecta'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(23010.43,6593.70,10,2197.90,'2027-01-01','2027-01-01',
    ARRAY(SELECT ('2027-01-01'::date+make_interval(months=>i))::date FROM generate_series(1,11) i),1166.42,'REDUCIR_PLAZO');
 IF (r->>'cantidadCuotas')::int<>8 OR (r->>'interesFuturoNuevo')::numeric<>605.43 OR (r->>'ahorroEstimado')::numeric<>560.99
 THEN RAISE EXCEPTION 'Caso de referencia plazo incorrecto'; END IF;
 s:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(23010.43,6593.70,10,2197.90,'2027-01-01','2027-01-01',
    ARRAY(SELECT ('2027-01-01'::date+make_interval(months=>i))::date FROM generate_series(1,11) i),1166.42,'REDUCIR_CUOTA');
 IF (s->>'cantidadCuotas')::int<>11 OR (s->>'cuotaReferencia')::numeric<>1568.08 OR (s->>'interesFuturoNuevo')::numeric<>832.20
 THEN RAISE EXCEPTION 'Caso de referencia cuota incorrecto'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(23010.43,6593.70,10,2197.90,'2027-01-01','2027-01-16',
    ARRAY(SELECT ('2027-01-01'::date+make_interval(months=>i))::date FROM generate_series(1,11) i),1166.42,'REDUCIR_CUOTA');
 SELECT sum((x->>'capital')::numeric),sum((x->>'interes')::numeric) INTO v_cap,v_interes FROM jsonb_array_elements(r->'cuotas') x;
 IF v_cap<>16416.73 OR v_interes<>(r->>'interesFuturoNuevo')::numeric
 OR (r->'cuotas'->10->>'saldo')::numeric<>0 OR (r->>'interesDevengado')::numeric<=0
 OR (r->>'ahorroEstimado')::numeric+(r->>'interesFuturoNuevo')::numeric+(r->>'interesDevengado')::numeric<>1166.42
 THEN RAISE EXCEPTION 'Invariante de fecha parcial incorrecta'; END IF;
 BEGIN
  PERFORM sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(1000,500,0,250,'2027-01-01','2027-02-01',f,0,'REDUCIR_PLAZO');
  RAISE EXCEPTION 'Se acepto fecha de vencimiento sin conciliacion';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DATOS_INVALIDOS|%' THEN RAISE; END IF; END;
 FOREACH v_rol IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_function_privilege(v_rol,'sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(bigint,bigint,text,numeric)','EXECUTE')
  THEN RAISE EXCEPTION 'Permiso directo indebido'; END IF;
 END LOOP;
 BEGIN
  PERFORM sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(-1,-1,'LIQUIDACION_TOTAL',null);
  RAISE EXCEPTION 'Se acepto identidad invalida';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PORTAL_ACCESO_DENEGADO|%' THEN RAISE; END IF; END;
END $$;
SELECT '229: calculo fechado, invariantes, referencia, permisos y rechazo aprobados' resultado;
