
DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; wc bigint; ws bigint; j jsonb; fijo jsonb; res jsonb; sede bigint; terminal bigint;
BEGIN
 j:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 fijo:=jsonb_build_object('modalidad','SUELDO_FIJO','monto',1500,'jornada',j);
 BEGIN
  PERFORM public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',2,'cargo',1,'horario',1,'vinculo',1,'condicionEconomica',fijo||'{"monto":0}'));
  RAISE EXCEPTION 'FAIL: alta inválida aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'RRHH_DATOS_INVALIDOS%' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_persona=2) THEN RAISE EXCEPTION 'FAIL: alta parcial'; END IF;
 w:=(public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',2,'cargo',1,'horario',1,'vinculo',1,'condicionEconomica',fijo))->>'idTrabajador')::bigint;
 wc:=(public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',3,'cargo',2,'vinculo',3,'condicionEconomica',jsonb_build_object('modalidad','SOLO_COMISION','monto',0)))->>'idTrabajador')::bigint;
 ws:=(public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',4,'cargo',2,'horario',2,'vinculo',1,'condicionEconomica',fijo))->>'idTrabajador')::bigint;
 IF (SELECT count(*) FROM sgi_asesores_privado.jornadas WHERE id_trabajador IN (w,ws))<>2 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=wc) THEN RAISE EXCEPTION 'FAIL: jornada incompatible'; END IF;
 INSERT INTO public.com_asesores VALUES(3,3,1,1,d,NULL),(4,4,1,1,d,NULL);
 INSERT INTO sgi_asesores_privado.politicas(desde,tasa_contado,tasa_financiada,motivo) VALUES(d,3,2,'Política sintética');
 INSERT INTO public.com_ventas_asesores VALUES(1,1,3,100,true),(2,2,4,100,true);
 IF (sgi_asesores_privado.previsualizar(1,false)->>'totalComision')::numeric IS DISTINCT FROM 300::numeric OR (sgi_asesores_privado.previsualizar(2,false)->>'totalComision')::numeric IS DISTINCT FROM 0::numeric THEN RAISE EXCEPTION 'FAIL: modalidad comisión'; END IF;
 IF EXISTS(SELECT 1 FROM public.com_asesores WHERE id_persona=2) THEN RAISE EXCEPTION 'FAIL: asesor ficticio'; END IF;
 IF (public.sp_asesores_mi_asistencia_v1(2)->>'minutos')::int IS DISTINCT FROM 240 OR (public.sp_asesores_mi_asistencia_v1(3)->>'aplicaAsistencia')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL: asistencia por modalidad'; END IF;
 INSERT INTO sgi_asesores_privado.sedes_asistencia(nombre,lat,lon,radio,precision_max,actor,motivo) VALUES('QA sede',0,0,100,50,1,'Sede sintética') RETURNING id INTO sede;
 INSERT INTO sgi_asesores_privado.terminales_asistencia(id_sede,nombre,huella,actor,motivo) VALUES(sede,'QA terminal',repeat('c',64),1,'Terminal sintético') RETURNING id INTO terminal;
 INSERT INTO sgi_asesores_privado.qr_asistencia(huella,id_sede,actor,emitido,vence,id_terminal) VALUES(encode(sha256(convert_to(repeat('a',64),'UTF8')),'hex'),sede,1,clock_timestamp(),clock_timestamp()+interval '25 seconds',terminal);
 PERFORM public.sp_asesores_marcar_v1(2,repeat('a',64),'ENTRADA',0,0,5);
 BEGIN
  PERFORM public.sp_asesores_marcar_v1(3,repeat('a',64),'ENTRADA',0,0,5);
  RAISE EXCEPTION 'FAIL: marcación de comisionista';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 INSERT INTO sgi_asesores_privado.qr_asistencia(huella,id_sede,actor,emitido,vence,id_terminal) VALUES(encode(sha256(convert_to(repeat('b',64),'UTF8')),'hex'),sede,1,clock_timestamp(),clock_timestamp()+interval '25 seconds',terminal);
 PERFORM public.sp_asesores_marcar_v1(2,repeat('b',64),'SALIDA',0,0,5);
 res:=public.sp_rrhh_validar_marcaciones_v1(1,w,d,'PRESENTE','Validación de jornada sintética');
 IF (res->>'estado') IS DISTINCT FROM 'PRESENTE' OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=w AND id_asesor IS NULL AND sueldo_base=1500) THEN RAISE EXCEPTION 'FAIL: asistencia oficial'; END IF;
 UPDATE rrhh_contratos_privado.contratos SET modalidad='DETERMINADO',fecha_inicio=d-5,fecha_fin=d-1 WHERE id_trabajador=w;
 IF rrhh_contratos_privado.dias_cubiertos(w,d-5,d)<>5 THEN RAISE EXCEPTION 'FAIL: cobertura contractual'; END IF;
 BEGIN
  PERFORM public.sp_asesores_mi_asistencia_v1(2);
  RAISE EXCEPTION 'FAIL: acceso vencido';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' THEN RAISE; END IF; END;
 IF has_function_privilege('anon','public.sp_rrhh_asistencia_registrar_v1(bigint,bigint,date,text,text)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: acceso público'; END IF;
 RAISE NOTICE 'RRHH: alta atómica, modalidades, comisión, asistencia, cobertura y permisos aprobados';
END $$;
