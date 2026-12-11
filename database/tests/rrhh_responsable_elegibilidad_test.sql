BEGIN;
DO $$
DECLARE r jsonb; e varchar; m varchar; dia date:=rrhh_contratos_privado.hoy(); id bigint;
BEGIN
 r:=public.fn_rrhh_contratos_historial(1,20);
 IF r#>>'{contratos,0,nombreUsuarioRegistro}' IS DISTINCT FROM 'Responsable De Prueba' THEN RAISE EXCEPTION 'No muestra nombre del responsable'; END IF;
 IF r#>>'{contratos,0,idUsuarioRegistro}' IS DISTINCT FROM '1' THEN RAISE EXCEPTION 'Se perdió el ID de auditoría'; END IF;
 INSERT INTO public.core_personas VALUES(199,'Futuro','De','Prueba');
 INSERT INTO public.rrhh_trabajadores(id_persona,id_estado_trabajador,fecha_ingreso) VALUES(199,1,dia+1) RETURNING id_trabajador INTO id;
 PERFORM public.fn_rrhh_registrar_contrato(1,id,'DETERMINADO',dia+1,dia+90,'Inicio futuro');
 CALL public.sp_listar_personas_sin_usuario(1,r,e,m);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r) x WHERE x->>'idPersona'='199' AND x->>'elegible'='false' AND x#>>'{contratoLaboral,estado}'='PENDIENTE_INICIO' AND x#>>'{contratoLaboral,fechaInicio}'=(dia+1)::text) THEN RAISE EXCEPTION 'Elegibilidad futura incorrecta'; END IF;
 IF public.fn_seguridad_acceso_laboral_permitido(199) THEN RAISE EXCEPTION 'Acceso prematuro'; END IF;
 IF NOT rrhh_contratos_privado.vigente(id,dia+1) THEN RAISE EXCEPTION 'Inicio no inclusivo'; END IF;
 IF has_function_privilege('anon','public.fn_rrhh_contratos_historial(bigint,bigint)','EXECUTE') OR has_function_privilege('anon','public.sp_listar_personas_sin_usuario(bigint)','EXECUTE') THEN RAISE EXCEPTION 'Permisos ampliados indebidamente'; END IF;
END $$;
ROLLBACK;
