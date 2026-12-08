DO $$ DECLARE b jsonb; d jsonb; f date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[]; BEGIN
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(12000,2000,12,3100,'2027-01-01','2027-01-01','2027-01-11',f,300,'REDUCIR_PLAZO');
 d:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v2(12000,2000,12,3100,'2027-01-01','2027-01-01','2027-01-12',f,300,'REDUCIR_PLAZO');
 IF (b->>'interesDevengado')::numeric<>38.71 OR (d->>'interesDevengado')::numeric<=38.71 OR (b->>'capitalDespues')::numeric<>10000 THEN RAISE EXCEPTION 'Devengo incorrecto'; END IF;
 IF has_function_privilege('anon','sgi_finanzas_privado.fn_prepago_proyeccion_efectiva_v1(bigint,bigint,text,numeric,date)','EXECUTE') OR has_function_privilege('sgi_backend_user','sgi_finanzas_privado.fn_prepago_proyeccion_efectiva_v1(bigint,bigint,text,numeric,date)','EXECUTE') THEN RAISE EXCEPTION 'Privilegio no previsto'; END IF;
 IF position('a.fecha_corte)' in pg_get_functiondef('sgi_finanzas_privado.sp_fin_prepago_prevalidar_aplicacion_v1(bigint,uuid)'::regprocedure))=0 THEN RAISE EXCEPTION 'Fecha de corte no aplicada'; END IF;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RAISE EXCEPTION 'Gate activado sin validación integral'; END IF;
END $$;