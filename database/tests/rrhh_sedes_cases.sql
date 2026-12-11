DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; a bigint; b bigint; terminal bigint; v bigint; v2 bigint; j jsonb; r jsonb;
BEGIN
 SELECT id_trabajador INTO STRICT w FROM public.rrhh_trabajadores WHERE id_persona=6;
 SELECT id INTO STRICT a FROM sgi_asesores_privado.sedes_asistencia WHERE nombre='QA sede';
 INSERT INTO sgi_asesores_privado.sedes_asistencia(nombre,lat,lon,radio,precision_max,actor,motivo) VALUES('QA segunda sede',0,0,100,50,1,'Sede sintética adicional') RETURNING id INTO b;
 INSERT INTO sgi_asesores_privado.terminales_asistencia(id_sede,nombre,huella,actor,motivo) VALUES(b,'QA segundo terminal',repeat('d',64),1,'Terminal sintético') RETURNING id INTO terminal;
 INSERT INTO sgi_asesores_privado.qr_asistencia(huella,id_sede,actor,emitido,vence,id_terminal) VALUES(encode(sha256(convert_to(repeat('e',64),'UTF8')),'hex'),b,1,clock_timestamp(),clock_timestamp()+interval '25 seconds',terminal);
 IF NOT sgi_asesores_privado.sede_trabajador_permitida(w,NULL,b) THEN RAISE EXCEPTION 'FAIL: política por defecto'; END IF;
 BEGIN PERFORM public.sp_rrhh_sedes_asignar_v1(6,w,NULL,'FIJA',ARRAY[a],'Intento de autoasignación'); RAISE EXCEPTION 'FAIL: autoasignación'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_sedes_asignar_v1(11,w,NULL,'FIJA',ARRAY[a],'Asignación de sede de prueba');v:=(r->>'version')::bigint;
 IF sgi_asesores_privado.sede_trabajador_permitida(w,NULL,b) OR NOT sgi_asesores_privado.sede_trabajador_permitida(w,NULL,a) THEN RAISE EXCEPTION 'FAIL: sede fija'; END IF;
 IF (public.sp_asesores_mi_asistencia_v1(6)->'sedesAutorizadas') ? 'QA segunda sede' THEN RAISE EXCEPTION 'FAIL: lista propia'; END IF;
 BEGIN PERFORM public.sp_asesores_marcar_v1(6,repeat('e',64),'ENTRADA',0,0,5); RAISE EXCEPTION 'FAIL: QR de sede restringida'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_sedes_asignar_v1(11,w,NULL,'TODAS',ARRAY[]::bigint[],'Versión antigua de prueba'); RAISE EXCEPTION 'FAIL: versión antigua'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_sedes_asignar_v1(11,w,v,'MULTIPLE',ARRAY[a,a],'Sede duplicada de prueba'); RAISE EXCEPTION 'FAIL: sede duplicada'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_sedes_asignar_v1(11,w,v,'MULTIPLE',ARRAY[a,b],'Asignación múltiple de prueba');v2:=(r->>'version')::bigint;
 IF NOT sgi_asesores_privado.sede_trabajador_permitida(w,NULL,b) THEN RAISE EXCEPTION 'FAIL: sede múltiple'; END IF;
 -- Renovar QR para la marcación admitida.
 INSERT INTO sgi_asesores_privado.qr_asistencia(huella,id_sede,actor,emitido,vence,id_terminal) VALUES(encode(sha256(convert_to(repeat('f',64),'UTF8')),'hex'),b,1,clock_timestamp(),clock_timestamp()+interval '25 seconds',terminal);
 PERFORM public.sp_asesores_marcar_v1(6,repeat('f',64),'ENTRADA',0,0,5);
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=w AND id_sede=b AND fecha=d) THEN RAISE EXCEPTION 'FAIL: marcación admitida'; END IF;
 PERFORM public.sp_rrhh_sedes_asignar_v1(11,w,v2,'TODAS',ARRAY[]::bigint[],'Apertura de sedes autorizada');
 IF (SELECT count(*) FROM sgi_asesores_privado.trabajador_sedes_versiones WHERE id_trabajador=w)<>3 THEN RAISE EXCEPTION 'FAIL: historial'; END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.sp_rrhh_sedes_listar_v1(11)->'trabajadores')x WHERE (x->>'id')::bigint=w AND jsonb_array_length(x->'historial')=3) THEN RAISE EXCEPTION 'FAIL: historial visible'; END IF;
 -- Las restricciones comerciales anteriores no se amplían al generalizar el QR.
 INSERT INTO sgi_asesores_privado.asesor_sedes_asistencia(id_asesor,modo,sedes,actor,motivo) VALUES(4,'FIJA',ARRAY[a],1,'Restricción comercial de prueba');
 IF sgi_asesores_privado.sede_trabajador_permitida((SELECT id_trabajador FROM public.rrhh_trabajadores WHERE id_persona=4),4,b) THEN RAISE EXCEPTION 'FAIL: restricción comercial perdida'; END IF;
 UPDATE sgi_asesores_privado.sedes_asistencia SET activa=false WHERE id=b;
 BEGIN PERFORM public.sp_rrhh_sedes_asignar_v1(11,w,(SELECT max(id) FROM sgi_asesores_privado.trabajador_sedes_versiones WHERE id_trabajador=w),'FIJA',ARRAY[b],'Sede inactiva de prueba'); RAISE EXCEPTION 'FAIL: sede inactiva'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 IF has_table_privilege('authenticated','sgi_asesores_privado.trabajador_sedes_versiones','SELECT') OR has_function_privilege('anon','public.sp_rrhh_sedes_asignar_v1(bigint,bigint,bigint,text,bigint[],text)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: acceso público'; END IF;
 RAISE NOTICE 'RRHH 334: permisos, sedes fijas y múltiples, QR, versiones e historial aprobados';
END $$;
