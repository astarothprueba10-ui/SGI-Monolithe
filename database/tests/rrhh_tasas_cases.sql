DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); w bigint; r jsonb; c bigint; general numeric;
BEGIN
 INSERT INTO public.core_personas VALUES(31,'Comisionista','QA','',true);
 w:=(public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',31,'cargo',2,'vinculo',3,'condicionEconomica',jsonb_build_object('modalidad','SOLO_COMISION','monto',0)))->>'idTrabajador')::bigint;
 INSERT INTO public.com_asesores VALUES(31,31,1,1,d,NULL);
 SELECT id_condicion INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w;
 r:=public.sp_asesores_fundamentos_listar_v2(1);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'asesores') a CROSS JOIN LATERAL jsonb_array_elements(a->'laborales') l WHERE (a->>'id')::int=31 AND (l->>'id')::bigint=c AND l->>'esquema'='SOLO_COMISION' AND l->>'idHorario' IS NULL) THEN RAISE EXCEPTION 'FAIL: condición laboral sin horario no visible'; END IF;
 INSERT INTO public.com_ventas_asesores VALUES(311,311,31,100,true),(312,312,31,100,true),(313,313,31,100,true);
 INSERT INTO public.ven_contratos VALUES(311,311,d),(312,312,d+1),(313,313,d+2);
 SELECT tasa_contado INTO general FROM sgi_asesores_privado.politicas WHERE desde<=d ORDER BY desde DESC LIMIT 1;
 BEGIN PERFORM public.sp_asesores_tasa_personalizada_v1(1,31,d,false,6,3,'No retroactivo'); RAISE EXCEPTION 'FAIL: vigencia hoy'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 PERFORM public.sp_asesores_tasa_personalizada_v1(1,31,d+1,false,6,3,'Personalización sintética');
 r:=sgi_asesores_privado.previsualizar(311,false);
 IF (r->>'totalComision')::numeric IS DISTINCT FROM general*100 THEN RAISE EXCEPTION 'FAIL: comisión histórica alterada'; END IF;
 r:=sgi_asesores_privado.previsualizar(312,false);
 IF (r->>'totalComision')::numeric IS DISTINCT FROM 600::numeric OR r->'items'->0->>'origenRegla' IS DISTINCT FROM 'ASESOR_PERSONALIZADA' OR r->'items'->0->>'idTasaPersonalizada' IS NULL OR (r->'items'->0->>'idCondicionLaboral')::bigint IS DISTINCT FROM c THEN RAISE EXCEPTION 'FAIL: tasa personalizada no aplicada'; END IF;
 PERFORM public.sp_asesores_tasa_personalizada_v1(1,31,d+2,true,NULL,NULL,'Retorno a política general');
 SELECT tasa_contado INTO general FROM sgi_asesores_privado.politicas WHERE desde<=d+2 ORDER BY desde DESC LIMIT 1;
 r:=sgi_asesores_privado.previsualizar(313,false);
 IF (r->>'totalComision')::numeric IS DISTINCT FROM general*100 OR r->'items'->0->>'origenRegla' IS DISTINCT FROM 'POLITICA_GENERAL' THEN RAISE EXCEPTION 'FAIL: retorno a general'; END IF;
 IF (SELECT count(*) FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w)<>1 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=w) THEN RAISE EXCEPTION 'FAIL: duplicación de condición laboral'; END IF;
 IF has_function_privilege('anon','public.sp_asesores_tasa_personalizada_v1(bigint,bigint,date,boolean,numeric,numeric,text)','EXECUTE') OR has_table_privilege('authenticated','sgi_asesores_privado.tasas_comision_asesor','SELECT') THEN RAISE EXCEPTION 'FAIL: acceso público'; END IF;
 RAISE NOTICE 'RRHH 339: vínculo, vigencias, tasas, retorno a general y permisos aprobados';
END $$;
