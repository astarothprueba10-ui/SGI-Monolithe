-- Ninguna operación real: sedes y actores sintéticos de la base desechable.
DO $$
DECLARE t1 bigint;t2 bigint;q1 text;q2 text;q3 text;h1 text:=repeat('a',64);h2 text:=repeat('b',64);r jsonb;
BEGIN
 INSERT INTO sgi_asesores_privado.sedes_asistencia(nombre,lat,lon,radio,precision_max,actor,motivo) VALUES('Oficina A',-6.79,-79.84,80,35,1,'Sede de prueba'),('Oficina B',-6.80,-79.85,80,35,1,'Sede de prueba'),('Oficina C',-6.81,-79.86,80,35,1,'Sede de prueba');
 t1:=(public.sp_asesores_terminal_alta_v1(1,1,'Recepción A',encode(sha256(convert_to(h1,'UTF8')),'hex'),'Alta autorizada de prueba')->>'id')::bigint;
 t2:=(public.sp_asesores_terminal_alta_v1(1,2,'Recepción B',encode(sha256(convert_to(h2,'UTF8')),'hex'),'Alta autorizada de prueba')->>'id')::bigint;
 BEGIN PERFORM public.sp_asesores_qr_terminal_v1(1,t1,h2); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_qr_terminal_v1(2,t1,h1); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_qr_v1(1,1,-6.79,-79.84,5); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 q1:=public.sp_asesores_qr_terminal_v1(1,t1,h1)->>'codigo';
 q2:=public.sp_asesores_qr_terminal_v1(1,t2,h2)->>'codigo';
 IF q1=q2 OR length(q1)<>64 THEN RAISE EXCEPTION 'QR no independiente'; END IF;
 BEGIN PERFORM public.sp_asesores_qr_terminal_v1(1,t1,h1); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_sedes_asignar_v1(1,2,'FIJA',ARRAY[1]::bigint[],'Restricción de prueba');
 BEGIN PERFORM public.sp_asesores_marcar_v1(2,q2,'ENTRADA',-6.80,-79.85,10); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_marcar_v1(2,q1,'ENTRADA',-6.80,-79.85,10); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_marcar_v1(2,q1,'ENTRADA',-6.79,-79.84,36); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_marcar_v1(2,q1,'ENTRADA',-6.79,-79.84,10);
 BEGIN PERFORM public.sp_asesores_marcar_v1(2,q1,'ENTRADA',-6.79,-79.84,10); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_sedes_asignar_v1(1,2,'MULTIPLE',ARRAY[1,2]::bigint[],'Traslado de prueba');
 PERFORM public.sp_asesores_marcar_v1(2,q2,'SALIDA',-6.80,-79.85,10);
 IF (SELECT count(*) FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=2 AND id_terminal IN(t1,t2))<>2 THEN RAISE EXCEPTION 'Evidencia terminal incorrecta'; END IF;
 PERFORM public.sp_asesores_terminal_revocar_v1(1,t2,'Revocación de prueba');
 BEGIN PERFORM public.sp_asesores_marcar_v1(3,q2,'ENTRADA',-6.80,-79.85,10); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_asesores_qr_terminal_v1(1,t2,h2); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO|%' THEN RAISE; END IF; END;
 -- Expirar el QR de prueba manteniendo las restricciones de duración.
 UPDATE sgi_asesores_privado.qr_asistencia SET emitido=clock_timestamp()-interval '60 seconds',vence=clock_timestamp()-interval '40 seconds' WHERE id_terminal=t1;
 BEGIN PERFORM public.sp_asesores_marcar_v1(3,q1,'ENTRADA',-6.79,-79.84,10); RAISE EXCEPTION 'FALLO_TEST'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO|%' THEN RAISE; END IF; END;
 q3:=public.sp_asesores_qr_terminal_v1(1,t1,h1)->>'codigo';
 PERFORM public.sp_asesores_marcar_v1(3,q3,'ENTRADA',-6.79,-79.84,10);
 r:=public.sp_asesores_terminales_listar_v1(1);
 IF r::text LIKE '%"huella"%' OR r::text LIKE '%'||h1||'%' THEN RAISE EXCEPTION 'Credencial expuesta'; END IF;
 IF has_function_privilege('anon','public.sp_asesores_qr_terminal_v1(bigint,bigint,text)','EXECUTE') OR has_function_privilege('authenticated','public.sp_asesores_terminal_alta_v1(bigint,bigint,text,text,text)','EXECUTE') THEN RAISE EXCEPTION 'Permisos inseguros'; END IF;
 IF jsonb_array_length(public.sp_asesores_mi_asistencia_v1(2)->'sedesAutorizadas')<>2 THEN RAISE EXCEPTION 'Sedes permitidas incorrectas'; END IF;
 RAISE NOTICE 'OK: QR por terminal, permisos, GPS, asignación, traslado, caducidad y revocación.';
END $$;
