DO $$
DECLARE b record; r jsonb; p date:=(date_trunc('month',rrhh_contratos_privado.hoy())-interval '1 month')::date; w bigint; c bigint; j bigint; l bigint; otra bigint; a bigint;
BEGIN
 FOR b IN SELECT * FROM rrhh_motor_baseline LOOP
  r:=CASE WHEN b.canal='GENERAL' THEN sgi_asesores_privado.preliquidar_trabajador(b.id,b.periodo,NULL) ELSE sgi_asesores_privado.preliquidar(b.id,b.periodo,NULL) END;
  IF r IS DISTINCT FROM b.datos THEN RAISE EXCEPTION 'FAIL: snapshot histórico alterado %',b.canal; END IF;
 END LOOP;
 IF (SELECT desde FROM sgi_asesores_privado.rrhh_motor_laboral_vigencia)<=rrhh_contratos_privado.hoy() THEN RAISE EXCEPTION 'FAIL: vigencia no futura'; END IF;
 -- Corte anterior solo en fixture desechable, para ensayar quincena cerrada.
 UPDATE sgi_asesores_privado.rrhh_motor_laboral_vigencia SET desde=p;
 INSERT INTO public.core_personas VALUES(3430,'Ex asesor','QA','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES(3430,'QA-MOTOR-343',1,1,1,1,p-10) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro)
 VALUES(w,'INDETERMINADO',p-10,'Contrato sintético motor compartido',1);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,w,p-10,1,'Condición sin enlace comercial legado',jsonb_build_object('modalidad','SUELDO_FIJO','monto',1500,'jornada',jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30)));
 SELECT id_jornada INTO j FROM sgi_asesores_privado.jornadas WHERE id_condicion=c;
 r:=public.sp_rrhh_asistencia_registrar_v1(1,w,p+1,'FALTA_PENDIENTE','Falta sintética sin id asesor'); a:=(r->>'id')::bigint;
 PERFORM public.sp_asesores_asistencia_decidir_v1(1,a,1,'INJUSTIFICADA','Falta comprobada en fixture');
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_asistencia=a AND id_asesor IS NOT NULL) THEN RAISE EXCEPTION 'FAIL: fixture debe carecer de id asesor'; END IF;
 INSERT INTO public.com_asesores VALUES(3430,3430,1,1,p-10,p-1);
 IF sgi_asesores_privado.canal_laboral_periodo(w,p)<>'GENERAL' THEN RAISE EXCEPTION 'FAIL: ex asesor excluido'; END IF;
 r:=sgi_asesores_privado.preliquidar_trabajador(w,p,NULL);
 IF (r->>'sueldo')::numeric<>750 THEN RAISE EXCEPTION 'FAIL: remuneración ex asesor %',r; END IF;
 IF (sgi_asesores_privado.preliquidar(3430,p,NULL)->>'sueldo')::numeric<>0 THEN RAISE EXCEPTION 'FAIL: sueldo comercial duplicado'; END IF;
 UPDATE public.com_asesores SET fecha_fin=NULL WHERE id_asesor=3430;
 IF sgi_asesores_privado.canal_laboral_periodo(w,p)<>'COMERCIAL' THEN RAISE EXCEPTION 'FAIL: canal comercial vigente'; END IF;
 r:=sgi_asesores_privado.preliquidar(3430,p,NULL);
 IF (r->>'sueldo')::numeric<>750 OR (r->>'descuentos')::numeric<>50 THEN RAISE EXCEPTION 'FAIL: salario o descuento sin enlace %',r; END IF;
 INSERT INTO sgi_asesores_privado.liquidaciones(id_asesor,periodo,hasta,id_moneda,estado,snapshot,total,huella,revisado_por,motivo)
 VALUES(3430,p,p+14,1,'REVISADA','{}',700,repeat('a',64),1,'Reserva comercial sintética') RETURNING id_liquidacion INTO l;
 INSERT INTO sgi_asesores_privado.liquidacion_conceptos(id_liquidacion,tipo,origen,importe,detalle) VALUES(l,'SUELDO',c,750,'{}');
 INSERT INTO sgi_asesores_privado.liquidaciones(id_trabajador,periodo,hasta,id_moneda,estado,snapshot,total,huella,revisado_por,motivo)
 VALUES(w,p,p+14,1,'REVISADA','{}',750,repeat('b',64),1,'Reserva general sintética') RETURNING id_liquidacion INTO otra;
 BEGIN
  INSERT INTO sgi_asesores_privado.liquidacion_conceptos(id_liquidacion,tipo,origen,importe,detalle) VALUES(otra,'SUELDO',c,750,'{}');
  RAISE EXCEPTION 'FAIL: sueldo duplicado entre canales';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 IF sgi_asesores_privado.canal_laboral_periodo(w,p)<>'CONFLICTO' THEN RAISE EXCEPTION 'FAIL: conflicto no visible'; END IF;
 RAISE NOTICE 'RRHH 343: snapshots, sueldo común, asesor histórico, identidad laboral y reservas cruzadas';
END $$;
