-- Casos sintéticos deterministas: no se crea ninguna marca en producción.
DO $$
DECLARE d date:=rrhh_contratos_privado.hoy()-1; w bigint; c bigint; j bigint; s bigint; t bigint; ent bigint; sal bigint; a bigint;
 h1 timestamptz:=(d::timestamp+interval '8 hours') AT TIME ZONE 'America/Lima';
 h2 timestamptz:=(d::timestamp+interval '12 hours') AT TIME ZONE 'America/Lima';
 r jsonb; jornada jsonb;
BEGIN
 INSERT INTO public.core_personas VALUES(3410,'Asistencia automática','QA','',true);
 INSERT INTO public.seg_usuarios VALUES(3410,3410,1);
 INSERT INTO public.seg_usuarios_roles(id_usuario,id_rol) VALUES(3410,2);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES(3410,'QA-AUTO-341',1,1,1,1,d-1) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro)
 VALUES(w,'INDETERMINADO',d-1,'Contrato sintético automático',1);
 jornada:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,w,d-1,1,'Condición automática sintética',jsonb_build_object('modalidad','SUELDO_FIJO','monto',1500,'jornada',jornada));
 SELECT id_jornada INTO STRICT j FROM sgi_asesores_privado.jornadas WHERE id_condicion=c;
 INSERT INTO sgi_asesores_privado.sedes_asistencia(nombre,lat,lon,radio,precision_max,actor,motivo)
 VALUES('QA auto 341',0,0,100,50,1,'Sede automática sintética') RETURNING id INTO s;
 INSERT INTO sgi_asesores_privado.terminales_asistencia(id_sede,nombre,huella,actor,motivo)
 VALUES(s,'QA auto terminal 341',encode(sha256(convert_to('rrhh-341-terminal','UTF8')),'hex'),1,'Terminal automático sintético') RETURNING id INTO t;
 INSERT INTO sgi_asesores_privado.qr_asistencia(huella,id_sede,actor,emitido,vence,id_terminal)
 VALUES(encode(sha256(convert_to('rrhh-341-entrada','UTF8')),'hex'),s,1,h1-interval '1 second',h1+interval '29 seconds',t),(encode(sha256(convert_to('rrhh-341-salida','UTF8')),'hex'),s,1,h2-interval '1 second',h2+interval '29 seconds',t);
 INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_trabajador,id_sede,id_jornada,id_condicion,actor,fecha,tipo,hora,distancia,precision_m,radio,qr_huella,id_terminal)
 VALUES(w,s,j,c,3410,d,'ENTRADA',h1,0,5,100,encode(sha256(convert_to('rrhh-341-entrada','UTF8')),'hex'),t) RETURNING id INTO ent;
 IF sgi_asesores_privado.validar_presencia_automatica(ent,h1) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: entrada sin salida'; END IF;
 INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_trabajador,id_sede,id_jornada,id_condicion,actor,fecha,tipo,hora,distancia,precision_m,radio,qr_huella,id_terminal)
 VALUES(w,s,j,c,3410,d,'SALIDA',h2,0,5,100,encode(sha256(convert_to('rrhh-341-salida','UTF8')),'hex'),t) RETURNING id INTO sal;
 IF sgi_asesores_privado.validar_presencia_automatica(sal,h2-interval '1 second') IS NOT NULL THEN RAISE EXCEPTION 'FAIL: hora incompatible'; END IF;
 UPDATE sgi_asesores_privado.qr_asistencia SET emitido=h2-interval '30 minutes 1 second',vence=h2-interval '29 minutes 31 seconds' WHERE huella=encode(sha256(convert_to('rrhh-341-salida','UTF8')),'hex');
 UPDATE sgi_asesores_privado.marcaciones_asistencia SET hora=h2-interval '30 minutes' WHERE id=sal;
 IF sgi_asesores_privado.validar_presencia_automatica(sal,h2-interval '30 minutes') IS NOT NULL THEN RAISE EXCEPTION 'FAIL: salida anticipada'; END IF;
 UPDATE sgi_asesores_privado.qr_asistencia SET emitido=h2-interval '1 second',vence=h2+interval '29 seconds' WHERE huella=encode(sha256(convert_to('rrhh-341-salida','UTF8')),'hex');
 UPDATE sgi_asesores_privado.marcaciones_asistencia SET hora=h2 WHERE id=sal;
 a:=sgi_asesores_privado.validar_presencia_automatica(sal,h2);
 IF a IS NULL OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_asistencia=a AND actor IS NULL AND estado='PRESENTE' AND descuento_propuesto=0) THEN RAISE EXCEPTION 'FAIL: presencia automática'; END IF;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_validaciones WHERE id_asistencia=a AND entrada=ent AND salida=sal AND actor IS NULL AND origen='SISTEMA')
  OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencia_eventos WHERE id_asistencia=a AND actor IS NULL AND evento='REGISTRO_AUTOMATICO' AND datos->>'origen'='SISTEMA') THEN RAISE EXCEPTION 'FAIL: trazabilidad del sistema'; END IF;
 IF sgi_asesores_privado.validar_presencia_automatica(sal,h2) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: doble validación'; END IF;
 r:=public.sp_rrhh_asistencia_listar_v1(1,d,d);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'registros') x WHERE (x->>'id')::bigint=a AND x->>'responsable'='Sistema (automático)' AND x->'validacionQr'->>'responsable'='Sistema (automático)') THEN RAISE EXCEPTION 'FAIL: responsable automático no visible'; END IF;
 PERFORM public.sp_asesores_asistencia_decidir_v1(1,a,1,'EXCLUIDA','Rectificación humana de prueba');
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_asistencia=a AND actor=1 AND version=2)
  OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencia_eventos WHERE id_asistencia=a AND actor=1 AND evento='RECTIFICACION') THEN RAISE EXCEPTION 'FAIL: rectificación humana'; END IF;
 IF has_function_privilege('anon','sgi_asesores_privado.validar_presencia_automatica(bigint,timestamptz)','EXECUTE') OR has_function_privilege('sigi_app_user','sgi_asesores_privado.validar_presencia_automatica(bigint,timestamptz)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: aprobación automática expuesta'; END IF;
 RAISE NOTICE 'RRHH 341: presencia automática, exclusiones básicas, trazabilidad, idempotencia y rectificación';
END $$;
