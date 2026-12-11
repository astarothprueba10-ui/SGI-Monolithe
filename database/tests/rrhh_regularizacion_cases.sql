
-- Regularización y nueva vigencia sobre personal preexistente.
DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; res jsonb; c bigint; c2 bigint; j jsonb; fijo jsonb;
BEGIN
 INSERT INTO public.core_personas VALUES(5,'Finanzas','Prueba','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES(5,'QA-5',1,1,1,d-20) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(w,'INDETERMINADO',d-20,'Contrato sintético',1);
 j:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 fijo:=jsonb_build_object('modalidad','SUELDO_FIJO','monto',1600,'jornada',j);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.sp_rrhh_remuneraciones_listar_v1(1)) x WHERE (x->>'idTrabajador')::bigint=w AND x->'historial'='[]'::jsonb) THEN RAISE EXCEPTION 'FAIL: personal sin condición no listado'; END IF;
 BEGIN
  PERFORM public.sp_rrhh_remuneracion_version_v1(2,w,NULL,d,1,'Regularización sintética',fijo);
  RAISE EXCEPTION 'FAIL: regularización sin permiso';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.sp_rrhh_remuneracion_version_v1(1,w,NULL,d-1,1,'Regularización retroactiva',fijo);
  RAISE EXCEPTION 'FAIL: regularización retroactiva';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 BEGIN
  PERFORM public.sp_rrhh_remuneracion_version_v1(1,w,NULL,d,1,'Regularización sin sueldo',fijo||'{"monto":0}');
  RAISE EXCEPTION 'FAIL: importe cero aceptado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_trabajador=w AND id_horario IS NOT NULL) THEN RAISE EXCEPTION 'FAIL: edición parcial'; END IF;
 res:=public.sp_rrhh_remuneracion_version_v1(1,w,NULL,d,1,'Regularización sintética',fijo); c:=(res->>'id')::bigint;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=w AND id_condicion=c AND desde=d) OR NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_trabajador=w AND id_horario=1) THEN RAISE EXCEPTION 'FAIL: jornada o ficha sin regularizar'; END IF;
 BEGIN
  PERFORM public.sp_rrhh_remuneracion_version_v1(1,w,NULL,d,1,'Repetición de regularización',fijo);
  RAISE EXCEPTION 'FAIL: condición duplicada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 res:=public.sp_rrhh_remuneracion_version_v1(1,w,c,d+1,1,'Versión salarial sintética',fijo||'{"monto":1800}'); c2:=(res->>'id')::bigint;
 IF (SELECT sueldo_mensual FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=c)<>1600 OR (SELECT sueldo_mensual FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=c2)<>1800 THEN RAISE EXCEPTION 'FAIL: versión modificó historial'; END IF;
 BEGIN
  UPDATE public.rrhh_trabajadores SET id_horario=2 WHERE id_trabajador=w;
  RAISE EXCEPTION 'FAIL: cambio paralelo de horario';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN
  UPDATE public.rrhh_trabajadores SET id_tipo_vinculo_laboral=3 WHERE id_trabajador=w;
  RAISE EXCEPTION 'FAIL: cambio paralelo de vínculo';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN
  INSERT INTO sgi_asesores_privado.condiciones_laborales(id_asesor,id_trabajador,desde,sueldo_mensual,id_moneda,id_horario,id_tipo_vinculo,generado_por,motivo,esquema)
  SELECT id_asesor,id_trabajador,d+2,sueldo_mensual,id_moneda,id_horario,id_tipo_vinculo,generado_por,'Intento por flujo legado','GENERAL'
  FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=c;
  RAISE EXCEPTION 'FAIL: condición incompatible por flujo legado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 IF (SELECT id_horario FROM public.rrhh_trabajadores WHERE id_trabajador=w)<>1 THEN RAISE EXCEPTION 'FAIL: se modificó la ficha'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_remuneracion_version_v1(bigint,bigint,bigint,date,bigint,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: RPC público'; END IF;
 RAISE NOTICE 'RRHH 330: regularización, atomicidad, versiones y permisos aprobados';
END $$;
