DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; wc bigint; c bigint; j jsonb; r jsonb; inc bigint; v integer; dia date:=d-1;
BEGIN
 INSERT INTO public.core_personas VALUES(6,'Incidencias','Marketing','',true);
 INSERT INTO public.seg_usuarios VALUES(6,6,1);
 INSERT INTO public.seg_usuarios_roles(id_usuario,id_rol) VALUES(6,2);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso) VALUES(6,'QA-INC',1,1,1,1,d-5) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(w,'INDETERMINADO',d-5,'Contrato sintético',1);
 j:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,w,d-5,1,'Condición sintética anterior',jsonb_build_object('modalidad','SUELDO_FIJO','monto',1500,'jornada',j));
 INSERT INTO sgi_asesores_privado.politicas_incidencias(desde,tolerancia,plazo,motivo,actor) VALUES(d-5,10,7,'Política de pruebas sintéticas',1);
 IF NOT (sgi_asesores_privado.incidencia_dia_rrhh(w,dia)->'alertas' ? 'INASISTENCIA') THEN RAISE EXCEPTION 'FAIL: falta no detectada'; END IF;
 r:=public.sp_rrhh_incidencias_listar_v1(6,dia,dia,true);
 IF jsonb_array_length(r->'trabajadores')<>1 OR (r->'trabajadores'->0->>'id')::bigint<>w THEN RAISE EXCEPTION 'FAIL: privacidad autoservicio'; END IF;
 r:=public.sp_rrhh_incidencia_solicitar_v1(6,999,dia,'PERMISO','Solicitud propia sintética',true); inc:=(r->>'id')::bigint;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.incidencias_laborales i WHERE i.id=inc AND i.id_trabajador=w AND i.id_asesor IS NULL) THEN RAISE EXCEPTION 'FAIL: identidad trabajador'; END IF;
 BEGIN PERFORM public.sp_rrhh_incidencia_solicitar_v1(6,NULL,dia,'PERMISO','Solicitud propia duplicada',true); RAISE EXCEPTION 'FAIL: duplicado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_incidencia_decidir_v1(6,w,dia,1,'FALTA_INJUSTIFICADA','Autoevaluación no autorizada'); RAISE EXCEPTION 'FAIL: autoevaluación'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_incidencia_decidir_v1(1,w,dia,1,'FALTA_INJUSTIFICADA','Ausencia completa comprobada en prueba'); v:=(r->>'version')::integer;
 IF v<>2 OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias a WHERE a.id_trabajador=w AND a.fecha=dia AND a.estado='INJUSTIFICADA' AND a.descuento_propuesto=50) THEN RAISE EXCEPTION 'FAIL: descuento diario único'; END IF;
 IF (SELECT count(*) FROM sgi_asesores_privado.incidencias_eventos e WHERE e.incidencia=inc)<>2 THEN RAISE EXCEPTION 'FAIL: historial de incidencia'; END IF;
 BEGIN PERFORM public.sp_rrhh_incidencia_decidir_v1(1,w,dia,1,'FALTA_INJUSTIFICADA','Decisión desactualizada de prueba'); RAISE EXCEPTION 'FAIL: versión antigua'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 SELECT id_trabajador INTO wc FROM public.rrhh_trabajadores WHERE id_persona=3;
 IF sgi_asesores_privado.incidencia_dia_rrhh(wc,d) IS NOT NULL THEN RAISE EXCEPTION 'FAIL: comisionista sin jornada'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_incidencias_listar_v1(bigint,date,date,boolean)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: acceso público'; END IF;
 RAISE NOTICE 'RRHH 331: alertas, privacidad, solicitudes, evaluación, descuento e historial aprobados';
END $$;
