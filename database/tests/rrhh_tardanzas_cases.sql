DO $$
DECLARE v integer; esperado numeric; real numeric; d date:=rrhh_contratos_privado.hoy(); r jsonb;
BEGIN
 FOREACH v IN ARRAY ARRAY[20,30,31,45,60,117] LOOP
  esperado:=round(1500::numeric/30/480*greatest(0,v-30),2);
  real:=sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,v,30,100);
  IF real IS DISTINCT FROM esperado THEN RAISE EXCEPTION 'FAIL: cálculo tardanza % %',v,real; END IF;
 END LOOP;
 IF sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,60,30,0)<>0 OR sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,60,30,50)<>1.56 OR sgi_asesores_privado.calcular_descuento_tardanza(1500,30,480,1000,30,100)<>50 THEN RAISE EXCEPTION 'FAIL: porcentaje o tope'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_incidencias WHERE descuento_tardanza) THEN RAISE EXCEPTION 'FAIL: retroactividad'; END IF;
 BEGIN PERFORM public.sp_rrhh_politica_tardanza_v1(11,d,30,1,true,100,'Política económica retrospectiva'); RAISE EXCEPTION 'FAIL: vigencia histórica'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 r:=public.sp_rrhh_politica_tardanza_v1(11,d+1,30,1,true,100,'Política económica futura sintética');
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_incidencias WHERE id=(r->>'id')::bigint AND descuento_tardanza AND porcentaje_tardanza=100) THEN RAISE EXCEPTION 'FAIL: configuración futura'; END IF;
 IF has_function_privilege('anon','public.sp_rrhh_politica_tardanza_v1(bigint,date,integer,integer,boolean,integer,text)','EXECUTE') THEN RAISE EXCEPTION 'FAIL: política pública'; END IF;
 RAISE NOTICE 'RRHH 342: fórmula, tolerancia, porcentaje, límite, vigencia y permisos';
END $$;

-- Política sintética y jornada anterior: nunca se ejecuta en Supabase.
DO $$
DECLARE hoy date:=rrhh_contratos_privado.hoy(); d date; w bigint; c bigint; j bigint; s bigint; t bigint; ent bigint; sal bigint; a bigint; h1 timestamptz; h2 timestamptz;
 e text; f text; r jsonb; p date; incid bigint; importe numeric; dia integer;
BEGIN
 INSERT INTO public.core_personas VALUES(3420,'Tardanzas','QA','',true);
 INSERT INTO public.seg_usuarios VALUES(3420,3420,1);
 INSERT INTO public.seg_usuarios_roles(id_usuario,id_rol) VALUES(3420,2);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES(3420,'QA-TAR-342',1,1,1,1,hoy-4) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro)
 VALUES(w,'INDETERMINADO',hoy-4,'Contrato sintético tardanzas',1);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,w,hoy-4,1,'Condición sintética tardanzas',jsonb_build_object('modalidad','SUELDO_FIJO','monto',1500,'jornada',jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30)));
 SELECT id_jornada INTO STRICT j FROM sgi_asesores_privado.jornadas WHERE id_condicion=c;
 SELECT id INTO STRICT s FROM sgi_asesores_privado.sedes_asistencia WHERE nombre='QA auto 341';
 SELECT id INTO STRICT t FROM sgi_asesores_privado.terminales_asistencia WHERE nombre='QA auto terminal 341';
 INSERT INTO sgi_asesores_privado.politicas_incidencias(desde,tolerancia,plazo,motivo,actor,descuento_tardanza,porcentaje_tardanza)
 VALUES(hoy-3,30,1,'Política retrospectiva solo fixture',1,true,100);
 FOR dia IN 1..2 LOOP
  d:=hoy-dia;
  h1:=(d::timestamp+interval '9 hours') AT TIME ZONE 'America/Lima'; h2:=(d::timestamp+interval '12 hours') AT TIME ZONE 'America/Lima';
  e:=encode(sha256(convert_to('rrhh-342-e-'||dia,'UTF8')),'hex'); f:=encode(sha256(convert_to('rrhh-342-s-'||dia,'UTF8')),'hex');
  INSERT INTO sgi_asesores_privado.qr_asistencia(huella,id_sede,actor,emitido,vence,id_terminal)
  VALUES(e,s,1,h1-interval '1 second',h1+interval '29 seconds',t),(f,s,1,h2-interval '1 second',h2+interval '29 seconds',t);
  INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_trabajador,id_sede,id_jornada,id_condicion,actor,fecha,tipo,hora,distancia,precision_m,radio,qr_huella,id_terminal)
  VALUES(w,s,j,c,3420,d,'ENTRADA',h1,0,5,100,e,t) RETURNING id INTO ent;
  INSERT INTO sgi_asesores_privado.marcaciones_asistencia(id_trabajador,id_sede,id_jornada,id_condicion,actor,fecha,tipo,hora,distancia,precision_m,radio,qr_huella,id_terminal)
  VALUES(w,s,j,c,3420,d,'SALIDA',h2,0,5,100,f,t) RETURNING id INTO sal;
  a:=sgi_asesores_privado.validar_presencia_automatica(sal,h2);
  IF a IS NULL THEN RAISE EXCEPTION 'FAIL: jornada tardía compatible sin presencia'; END IF;
  r:=sgi_asesores_privado.tardanza_economica(w,d);
  IF (r->>'importe')::numeric IS DISTINCT FROM 6.25 OR (r->>'minutos')::integer IS DISTINCT FROM 30 THEN RAISE EXCEPTION 'FAIL: importe integrado %',r; END IF;
  IF dia=1 THEN
   IF r->>'estado' IS DISTINCT FROM 'PROVISIONAL' THEN RAISE EXCEPTION 'FAIL: plazo vigente %',r; END IF;
   BEGIN PERFORM public.sp_rrhh_incidencia_decidir_v1(1,w,d,0,'DESCUENTO_TARDANZA','Confirmación antes de plazo sin solicitud'); RAISE EXCEPTION 'FAIL: confirmación prematura'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
   r:=public.sp_rrhh_incidencia_solicitar_v1(3420,NULL,d,'TARDANZA','Justificación sintética del retraso',true); incid:=(r->>'id')::bigint;
   IF sgi_asesores_privado.tardanza_economica(w,d)->>'estado' IS DISTINCT FROM 'JUSTIFICACION_PENDIENTE' THEN RAISE EXCEPTION 'FAIL: justificación no bloquea'; END IF;
   PERFORM public.sp_rrhh_incidencia_decidir_v1(1,w,d,1,'SIN_AJUSTE','Justificación aceptada en caso sintético');
   IF sgi_asesores_privado.tardanza_economica(w,d)->>'estado' IS DISTINCT FROM 'EXONERADO' THEN RAISE EXCEPTION 'FAIL: exoneración'; END IF;
  ELSE
   IF r->>'estado' IS DISTINCT FROM 'CONFIRMADO' OR sgi_asesores_privado.incidencia_estado_rrhh(w,d)->>'estado' IS DISTINCT FROM 'RESUELTA' THEN RAISE EXCEPTION 'FAIL: vencimiento automático %',r; END IF;
   p:=CASE WHEN extract(day from d)<=15 THEN date_trunc('month',d)::date ELSE date_trunc('month',d)::date+15 END;
   r:=sgi_asesores_privado.preliquidar_trabajador(w,p,NULL);
   IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'items') x WHERE x->>'tipo'='DESCUENTO' AND (x->>'origen')::bigint=a AND (x->>'importe')::numeric=-6.25 AND x->'detalle'->>'motivo'='TARDANZA') THEN RAISE EXCEPTION 'FAIL: descuento no incorporado %',r; END IF;
   IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.sp_rrhh_asistencia_listar_v1(1,d,d)->'registros') x WHERE (x->>'id')::bigint=a AND (x->'descuentoTardanza'->>'importe')::numeric=6.25) THEN RAISE EXCEPTION 'FAIL: asistencia sin importe único'; END IF;
  END IF;
 END LOOP;
 RAISE NOTICE 'RRHH 342 integrado: presencia, plazo, solicitud, exoneración, vencimiento, concepto e historial';
END $$;
