DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; c bigint; r jsonb; j jsonb; general numeric;
BEGIN
 j:=jsonb_build_object('minutos',array_fill(240,ARRAY[7]),'entradas',array_fill(480,ARRAY[7]),'salidas',array_fill(720,ARRAY[7]),'pausas',array_fill(0,ARRAY[7]),'divisor',30);
 INSERT INTO public.core_personas VALUES(3450,'Mixto','QA','',true);
 w:=(public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',3450,'cargo',2,'horario',1,'vinculo',1,'condicionEconomica',jsonb_build_object('modalidad','SUELDO_COMISION','monto',1800,'jornada',j)))->>'idTrabajador')::bigint;
 SELECT id_condicion INTO STRICT c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w AND esquema='SUELDO_COMISION' AND sueldo_mensual=1800;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=w AND id_condicion=c) THEN RAISE EXCEPTION 'FAIL: sin jornada mixta'; END IF;
 INSERT INTO public.com_asesores VALUES(3450,3450,1,1,d,NULL);
 INSERT INTO public.com_ventas_asesores VALUES(34501,34501,3450,100,true),(34502,34502,3450,100,true);
 INSERT INTO public.ven_contratos VALUES(34501,34501,d),(34502,34502,d+1);
 SELECT tasa_contado INTO general FROM sgi_asesores_privado.politicas WHERE desde<=d ORDER BY desde DESC LIMIT 1;
 PERFORM public.sp_asesores_tasa_personalizada_v1(1,3450,d+1,false,6,3,'Tasa mixta sintética');
 r:=sgi_asesores_privado.previsualizar(34501,false);
 IF (r->>'totalComision')::numeric IS DISTINCT FROM general*100 THEN RAISE EXCEPTION 'FAIL: mixta general %',r; END IF;
 r:=sgi_asesores_privado.previsualizar(34502,false);
 IF (r->>'totalComision')::numeric IS DISTINCT FROM 600::numeric OR r->'items'->0->>'origenRegla' IS DISTINCT FROM 'ASESOR_PERSONALIZADA' THEN RAISE EXCEPTION 'FAIL: mixta personalizada %',r; END IF;
 IF (SELECT count(*) FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w)<>1 THEN RAISE EXCEPTION 'FAIL: condición duplicada'; END IF;
 BEGIN
  PERFORM sgi_asesores_privado.insertar_condicion_vinculo_rrhh(1,w,d+2,1,3,'Vínculo inválido sintético',jsonb_build_object('modalidad','SUELDO_COMISION','monto',1800,'jornada',j));
  RAISE EXCEPTION 'FAIL: modalidad mixta por servicios';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 RAISE NOTICE 'RRHH 345: alta mixta, jornada, sueldo, tasas generales y personalizadas, vínculo y fuente única';
END $$;
