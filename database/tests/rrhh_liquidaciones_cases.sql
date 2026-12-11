DO $$
DECLARE hoy date:=rrhh_contratos_privado.hoy(); periodo date:=(date_trunc('month',hoy)-interval '1 month')::date; w bigint; b bigint; l bigint; r jsonb; h text; fin date;
BEGIN
 INSERT INTO public.core_personas VALUES(7,'Remuneración','Honorarios','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES(7,'QA-LIQ',1,3,1,periodo) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(w,'INDETERMINADO',periodo,'Contrato sintético',1);
 PERFORM sgi_asesores_privado.insertar_condicion_rrhh(1,w,periodo,NULL,'Honorarios de prueba',jsonb_build_object('modalidad','HONORARIOS_FIJOS','monto',2000));
 r:=public.sp_rrhh_preliquidar_v1(1,w,periodo);
 IF (r->>'total')::numeric<>1000 OR (r->>'comisiones')::numeric<>0 OR NOT (r->>'listo')::boolean THEN RAISE EXCEPTION 'FAIL: honorarios %',r; END IF;
 r:=public.sp_rrhh_bono_v1(1,w,periodo,'EXTRAORDINARIO','Bono prueba',1,100,'Bono autorizado de prueba'); b:=(r->>'id')::bigint;
 BEGIN PERFORM public.sp_rrhh_bono_v1(1,w,periodo,'EXTRAORDINARIO','Bono prueba',1,100,'Bono duplicado de prueba'); RAISE EXCEPTION 'FAIL: duplicado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_preliquidar_v1(1,w,periodo); h:=r->>'huella';
 IF (r->>'total')::numeric<>1100 THEN RAISE EXCEPTION 'FAIL: bono %',r; END IF;
 BEGIN PERFORM public.sp_rrhh_liquidacion_revisar_v1(1,w,periodo,repeat('0',64),'Revisión con huella incorrecta'); RAISE EXCEPTION 'FAIL: huella'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_liquidacion_revisar_v1(1,w,periodo,h,'Revisión de liquidación de prueba'); l:=(r->>'id')::bigint;
 IF (SELECT count(*) FROM sgi_asesores_privado.liquidacion_conceptos WHERE id_liquidacion=l AND activo)<>2 THEN RAISE EXCEPTION 'FAIL: reserva de conceptos'; END IF;
 BEGIN UPDATE sgi_asesores_privado.liquidaciones SET estado='APROBADA' WHERE id_liquidacion=l; RAISE EXCEPTION 'FAIL: aprobación financiera prematura'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM public.sp_rrhh_bono_anular_v1(1,b,'Bono reservado no se anula'); RAISE EXCEPTION 'FAIL: bono reservado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 PERFORM public.sp_rrhh_liquidacion_anular_v1(1,l,h,'Anulación de revisión de prueba');
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos WHERE id_liquidacion=l AND activo) THEN RAISE EXCEPTION 'FAIL: conceptos no liberados'; END IF;
 PERFORM public.sp_rrhh_bono_anular_v1(1,b,'Anulación del bono de prueba');
 IF (public.sp_rrhh_preliquidar_v1(1,w,periodo)->>'total')::numeric<>1000 THEN RAISE EXCEPTION 'FAIL: bono anulado sigue incluido'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_preliquidar_v1(bigint,bigint,date)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: acceso público'; END IF;
 RAISE NOTICE 'RRHH 332: honorarios, bonos, huella, reserva y anulación aprobados';
END $$;

DO $$
DECLARE hoy date:=rrhh_contratos_privado.hoy(); periodo date:=(date_trunc('month',hoy)-interval '1 month')::date; w bigint; aid bigint; l bigint; r jsonb; h text; j jsonb;
BEGIN
 INSERT INTO public.core_personas VALUES(8,'Remuneración','Planilla','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES(8,'QA-LIQ-PLAN',1,1,1,1,periodo+5) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,fecha_fin,motivo,id_usuario_registro)
 VALUES(w,'DETERMINADO',periodo+5,periodo+9,'Contrato sintético de cinco días',1);
 j:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 PERFORM sgi_asesores_privado.insertar_condicion_rrhh(1,w,periodo+5,1,'Sueldo inicial sintético',jsonb_build_object('modalidad','SUELDO_FIJO','monto',1500,'jornada',j));
 r:=public.sp_rrhh_preliquidar_v1(1,w,periodo);
 IF (r->>'sueldo')::numeric<>250 THEN RAISE EXCEPTION 'FAIL: prorrateo por cinco días %',r; END IF;
 r:=public.sp_rrhh_asistencia_registrar_v1(1,w,periodo+6,'FALTA_PENDIENTE','Falta pendiente de prueba'); aid:=(r->>'id')::bigint;
 r:=public.sp_rrhh_preliquidar_v1(1,w,periodo);
 IF (r->>'listo')::boolean THEN RAISE EXCEPTION 'FAIL: falta pendiente no bloqueó'; END IF;
 PERFORM public.sp_asesores_asistencia_decidir_v1(1,aid,1,'INJUSTIFICADA','Evaluación de falta sintética');
 r:=public.sp_rrhh_preliquidar_v1(1,w,periodo); h:=r->>'huella';
 IF (r->>'descuentos')::numeric<>50 OR (r->>'total')::numeric<>200 OR NOT (r->>'listo')::boolean THEN RAISE EXCEPTION 'FAIL: descuento oficial %',r; END IF;
 r:=public.sp_rrhh_liquidacion_revisar_v1(1,w,periodo,h,'Revisión de planilla sintética'); l:=(r->>'id')::bigint;
 PERFORM public.sp_asesores_asistencia_decidir_v1(1,aid,2,'PRESENTE','Rectificación posterior de prueba');
 IF (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=l)<>'OBSERVADA' THEN RAISE EXCEPTION 'FAIL: revisión no observada'; END IF;
 PERFORM public.sp_rrhh_liquidacion_anular_v1(1,l,h,'Anulación de revisión observada');
 IF (public.sp_rrhh_preliquidar_v1(1,w,periodo)->>'total')::numeric<>250 THEN RAISE EXCEPTION 'FAIL: descuento rectificado'; END IF;
 RAISE NOTICE 'RRHH 332: prorrateo contractual, descuento oficial y revisión observada aprobados';
END $$;
