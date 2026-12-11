DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; wc bigint; c bigint; c2 bigint; r jsonb; j jsonb; fijo jsonb;
BEGIN
 -- El personal de Gerencia de prueba obtiene el permiso adicional que exige la transición.
 INSERT INTO public.seg_permisos(codigo) VALUES('hr.edit') ON CONFLICT DO NOTHING;
 INSERT INTO public.seg_roles_permisos SELECT 4,id_permiso FROM public.seg_permisos WHERE codigo='hr.edit' ON CONFLICT DO NOTHING;
 INSERT INTO public.core_personas VALUES(14,'Transición','Planilla','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso) VALUES(14,'QA-TRANS',1,2,1,1,d-10) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(w,'INDETERMINADO',d-10,'Contrato sintético de transición',1);
 j:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,w,d-10,2,'Condición previa de prueba',jsonb_build_object('modalidad','SUELDO_FIJO','monto',1000,'jornada',j));
 j:=jsonb_build_object('minutos',ARRAY[480,480,480,480,480,0,0],'entradas',ARRAY[480,480,480,480,480,-1,-1],'salidas',ARRAY[1020,1020,1020,1020,1020,-1,-1],'pausas',ARRAY[60,60,60,60,60,0,0],'divisor',30);
 fijo:=jsonb_build_object('modalidad','SUELDO_FIJO','monto',2000,'jornada',j);
 BEGIN PERFORM public.sp_rrhh_transicion_laboral_v1(1,w,c,d,1,1,'RRHH no puede autorizar transición',fijo); RAISE EXCEPTION 'FAIL: autorización'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_DENEGADO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_transicion_laboral_v1(11,w,c,d-1,1,1,'Cambio retroactivo no permitido',fijo); RAISE EXCEPTION 'FAIL: retroactividad'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 BEGIN PERFORM public.sp_rrhh_transicion_laboral_v1(11,w,c,d,1,1,'Cambio con importe inválido de prueba',fijo||'{"monto":0}'); RAISE EXCEPTION 'FAIL: importe cero'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 IF (SELECT id_horario FROM public.rrhh_trabajadores WHERE id_trabajador=w)<>2 THEN RAISE EXCEPTION 'FAIL: cambio parcial'; END IF;
 r:=public.sp_rrhh_transicion_laboral_v1(11,w,c,d,1,1,'Cambio a tiempo completo autorizado',fijo);c2:=(r->>'id')::bigint;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_condicion=c2 AND desde=d AND minutos[1]=480) OR NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_trabajador=w AND id_horario=1) OR (SELECT sueldo_mensual FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=c)<>1000 THEN RAISE EXCEPTION 'FAIL: nueva condición o historial'; END IF;
 BEGIN PERFORM public.sp_rrhh_transicion_laboral_v1(11,w,c,d,2,1,'Cambio de versión desactualizada',fijo); RAISE EXCEPTION 'FAIL: versión antigua'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 BEGIN UPDATE public.rrhh_trabajadores SET id_horario=2 WHERE id_trabajador=w; RAISE EXCEPTION 'FAIL: cambio paralelo'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 -- Asesor interno con contrato nuevo desde hoy; preservar la condición anterior.
 INSERT INTO public.core_personas VALUES(15,'Transición','Comercial','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso) VALUES(15,'QA-TRANS-C',2,3,1,d-10) RETURNING id_trabajador INTO wc;
 INSERT INTO public.com_asesores VALUES(15,15,1,1,d-10,NULL);
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,fecha_fin,motivo,id_usuario_registro) VALUES(wc,'DETERMINADO',d-10,d-1,'Contrato anterior de prueba',1);
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(wc,'INDETERMINADO',d,'Contrato nuevo de prueba',1);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,wc,d-10,NULL,'Comisión previa de prueba',jsonb_build_object('modalidad','SOLO_COMISION','monto',0));
 r:=public.sp_rrhh_transicion_laboral_v1(11,wc,c,d,1,1,'Cambio autorizado de vínculo y sueldo',fijo);c2:=(r->>'id')::bigint;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=c AND esquema='SOLO_COMISION' AND sueldo_mensual=0) OR NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=c2 AND esquema='SUELDO_FIJO' AND id_asesor=15 AND sueldo_mensual=2000) OR NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_trabajador=wc AND id_tipo_vinculo_laboral=1 AND id_horario=1) THEN RAISE EXCEPTION 'FAIL: transición comercial'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_transicion_laboral_v1(bigint,bigint,bigint,date,bigint,integer,text,jsonb)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: acceso público'; END IF;
 RAISE NOTICE 'RRHH 335: transición atómica, jornada, permisos, vínculo y conservación histórica aprobados';
END $$;

-- Inversa sueldo a comisión y conservación de reglas por fecha de firma.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.elegibilidad(p bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('elegible',true,'fechaFirma',coalesce((SELECT fecha_firma FROM public.ven_contratos WHERE id_venta=p ORDER BY id_contrato DESC LIMIT 1),rrhh_contratos_privado.hoy()),'modalidad','CONTADO','precio',10000)
 $$;
DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; c bigint; n bigint; j jsonb; r jsonb; com jsonb:='{"modalidad":"SOLO_COMISION","monto":0}'; fijo jsonb; w2 bigint; c2 bigint;
BEGIN
 INSERT INTO public.core_personas VALUES(16,'Transición','Comisión','',true),(17,'Transición','Sin contrato nuevo','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso) VALUES(16,'QA-TRANS-INV',2,1,1,1,d-10) RETURNING id_trabajador INTO w;
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso) VALUES(17,'QA-TRANS-BLOCK',1,1,1,1,d-10) RETURNING id_trabajador INTO w2;
 INSERT INTO public.com_asesores VALUES(16,16,1,1,d-10,NULL);
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,fecha_fin,motivo,id_usuario_registro) VALUES(w,'DETERMINADO',d-10,d-1,'Contrato anterior de prueba',1);
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(w,'INDETERMINADO',d,'Contrato nuevo de prueba',1),(w2,'INDETERMINADO',d-10,'Contrato anterior de prueba',1);
 j:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 fijo:=jsonb_build_object('modalidad','SUELDO_FIJO','monto',1500,'jornada',j);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,w,d-10,1,'Sueldo previo de prueba',fijo);
 c2:=sgi_asesores_privado.insertar_condicion_rrhh(1,w2,d-10,1,'Sueldo previo de prueba',fijo);
 BEGIN PERFORM public.sp_rrhh_transicion_laboral_v1(11,w2,c2,d,NULL,3,'Cambio sin contrato nuevo de prueba','{"modalidad":"HONORARIOS_FIJOS","monto":1000}'); RAISE EXCEPTION 'FAIL: cambio de vínculo sin nuevo contrato'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 INSERT INTO public.com_ventas_asesores VALUES(160,160,16,100,true),(161,161,16,100,true);
 INSERT INTO public.ven_contratos VALUES(160,160,d-1),(161,161,d);
 BEGIN PERFORM public.sp_rrhh_transicion_laboral_v1(11,w,c,d,NULL,3,'Cambio con venta firmada hoy',com); RAISE EXCEPTION 'FAIL: venta firmada no protegida'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 DELETE FROM public.ven_contratos WHERE id_contrato=161;
 -- Política anterior válida para la venta de ayer; la nueva regla solo afecta ventas posteriores.
 INSERT INTO sgi_asesores_privado.politicas(desde,tasa_contado,tasa_financiada,motivo) VALUES(d-10,3,2,'Política anterior de prueba');
 r:=public.sp_rrhh_transicion_laboral_v1(11,w,c,d,NULL,3,'Cambio autorizado a solo comisión',com);n:=(r->>'id')::bigint;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales WHERE id_condicion=n AND esquema='SOLO_COMISION' AND id_horario IS NULL AND sueldo_mensual=0) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_condicion=n) OR NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_trabajador=w AND id_tipo_vinculo_laboral=3 AND id_horario IS NULL) THEN RAISE EXCEPTION 'FAIL: obligación de jornada no retirada'; END IF;
 INSERT INTO public.ven_contratos VALUES(161,161,d);
 IF (sgi_asesores_privado.previsualizar(160,false)->>'totalComision')::numeric IS DISTINCT FROM 0::numeric OR (sgi_asesores_privado.previsualizar(161,false)->>'totalComision')::numeric IS DISTINCT FROM 300::numeric THEN RAISE EXCEPTION 'FAIL: reglas por fecha de firma'; END IF;
 RAISE NOTICE 'RRHH 335: transición inversa, contrato nuevo y comisión por fecha de firma aprobados';
END $$;
