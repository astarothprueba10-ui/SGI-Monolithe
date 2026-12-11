DO $$
DECLARE w bigint; r jsonb;
BEGIN
 INSERT INTO public.core_personas VALUES(18,'Compatibilidad','Legado','',true),(19,'Compatibilidad','Estricto','',true),(20,'Compatibilidad','Nulo','',true);
 r:=public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',18,'cargo',1,'horario',1,'vinculo',1)); w:=(r->>'idTrabajador')::bigint;
 IF w IS NULL OR EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=w) THEN RAISE EXCEPTION 'FAIL: alta legada debe quedar pendiente'; END IF;
 BEGIN PERFORM public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',20,'cargo',1,'horario',1,'vinculo',1,'condicionEconomica',NULL)); RAISE EXCEPTION 'FAIL: JSON null aceptado'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'RRHH_DATOS_INVALIDOS%' THEN RAISE; END IF; END;
 UPDATE sgi_asesores_privado.rrhh_compatibilidad_alta SET permitir_alta_legada=false WHERE unico;
 BEGIN PERFORM public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('persona',19,'cargo',1,'horario',1,'vinculo',1)); RAISE EXCEPTION 'FAIL: alta sin condición en modo estricto'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'RRHH_DATOS_INVALIDOS%' THEN RAISE; END IF; END;
 IF EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_persona IN (19,20)) THEN RAISE EXCEPTION 'FAIL: alta parcial'; END IF;
 IF has_table_privilege('authenticated','sgi_asesores_privado.rrhh_compatibilidad_alta','UPDATE') THEN RAISE EXCEPTION 'FAIL: puente público'; END IF;
 UPDATE sgi_asesores_privado.rrhh_compatibilidad_alta SET permitir_alta_legada=true WHERE unico;
 RAISE NOTICE 'RRHH 336: puente temporal, rechazo de null y modo estricto aprobados';
END $$;
