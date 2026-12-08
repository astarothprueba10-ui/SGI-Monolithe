DO $$
DECLARE b jsonb; c jsonb; f date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[];
 origen date; p bigint; rol text;
BEGIN
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(12000,2000,12,3100,'2027-01-01','2027-01-01','2027-01-11',f,300,'REDUCIR_PLAZO');
 SELECT jsonb_agg(q-'saldo' ORDER BY ord) INTO c FROM jsonb_array_elements(b->'cuotas') WITH ORDINALITY x(q,ord);
 origen:=sgi_finanzas_privado.fn_prepago_validar_origen_v1(b,10000,'2027-01-11',12,(b->>'interesFuturoNuevo')::numeric,c);
 IF origen IS DISTINCT FROM '2027-01-01'::date THEN RAISE EXCEPTION 'Origen incorrecto'; END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_origen_v1(b,10000,'2027-01-11',12,(b->>'interesFuturoNuevo')::numeric,jsonb_set(c,'{0,capital}','999'::jsonb));
 RAISE EXCEPTION 'Cronograma alterado aceptado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONCILIACION|%' THEN RAISE; END IF; END;
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_validar_origen_v1(b,10000,'2027-01-11',15,(b->>'interesFuturoNuevo')::numeric,c);
 RAISE EXCEPTION 'Tasa alterada aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONCILIACION|%' THEN RAISE; END IF; END;
 SELECT id_plan_pago INTO p FROM public.pag_planes_pago WHERE numero_version=1 LIMIT 1;
 IF p IS NOT NULL THEN
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_origen_persistido_v1(p);
 RAISE EXCEPTION 'Version original aceptada como prepago';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONCILIACION|%' THEN RAISE; END IF; END;
 END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_portal_prepago_base_v2(-1,-1);
 RAISE EXCEPTION 'Actor invalido aceptado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PORTAL_ACCESO_DENEGADO|%' THEN RAISE; END IF; END;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
 IF has_function_privilege(rol,'sgi_finanzas_privado.sp_portal_prepago_base_v2(bigint,bigint)','EXECUTE')
 OR has_function_privilege(rol,'sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(bigint,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'Acceso prematuro'; END IF;
 END LOOP;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RAISE EXCEPTION 'Gate abierto'; END IF;
END $$;
SELECT '241: origen, cronograma, tasa, identidad y bloqueo aprobados' resultado;
