\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE dia date:=rrhh_contratos_privado.hoy(); r jsonb; estado varchar; mensaje varchar; id bigint; version bigint;
BEGIN
 IF (SELECT count(*) FROM cron.jobs)<>2 THEN RAISE EXCEPTION 'No se programaron ambos jobs'; END IF;
 IF NOT public.fn_seguridad_acceso_laboral_permitido(102) THEN RAISE EXCEPTION 'Se bloqueó un expediente histórico'; END IF;
 IF NOT public.fn_seguridad_acceso_laboral_permitido(999) THEN RAISE EXCEPTION 'Se bloqueó una cuenta sin vínculo laboral'; END IF;
 CALL public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('informacionPersonal',jsonb_build_object('idPersona',105),'informacionLaboral',jsonb_build_object('fechaIngreso',dia)),r,estado,mensaje);
 IF estado<>'DATOS_INVALIDOS' OR EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_persona=105) THEN RAISE EXCEPTION 'Alta sin contrato permitida'; END IF;
 CALL public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('informacionPersonal',jsonb_build_object('idPersona',105),'informacionLaboral',jsonb_build_object('fechaIngreso',dia),'contratoLaboral',jsonb_build_object('modalidad','DETERMINADO','fechaFin',dia+10)),r,estado,mensaje);
 IF estado<>'OK' THEN RAISE EXCEPTION 'Alta falló: % %',estado,mensaje; END IF;
 id:=(r->>'idTrabajador')::bigint;
 IF NOT rrhh_contratos_privado.vigente(id,dia+10) OR rrhh_contratos_privado.vigente(id,dia+11) THEN RAISE EXCEPTION 'Vencimiento inclusivo incorrecto'; END IF;
 PERFORM public.fn_rrhh_registrar_contrato(1,20,'DETERMINADO',dia-60,dia-1,'Regularización');
 IF public.fn_seguridad_acceso_laboral_permitido(102) OR public.fn_seguridad_token_vigente(2,0) THEN RAISE EXCEPTION 'Acceso vencido permitido'; END IF;
 IF (SELECT id_estado_usuario FROM public.seg_usuarios WHERE id_usuario=2)<>2 THEN RAISE EXCEPTION 'Cuenta no deshabilitada'; END IF;
 IF EXISTS(SELECT 1 FROM public.seg_sesiones WHERE id_usuario=2 AND fecha_revocacion IS NULL) THEN RAISE EXCEPTION 'No se revocó la sesión'; END IF;
 BEGIN
  UPDATE public.seg_usuarios SET id_estado_usuario=1 WHERE id_usuario=2;
  RAISE EXCEPTION 'Activación directa permitida';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%CONTRATO_NO_VIGENTE%' THEN RAISE; END IF; END;
 BEGIN
  INSERT INTO public.com_asignaciones_prospecto(id_asesor) VALUES(2);
  RAISE EXCEPTION 'Asignación permitida';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE 'ASESOR_INVALIDO%' THEN RAISE; END IF; END;
 PERFORM public.fn_rrhh_registrar_contrato(1,20,'DETERMINADO',dia,dia+30,'Renovación continua');
 IF (SELECT id_estado_usuario FROM public.seg_usuarios WHERE id_usuario=2)<>1 THEN RAISE EXCEPTION 'Cuenta no reactivada'; END IF;
 SELECT version_sesiones INTO version FROM public.seg_usuarios WHERE id_usuario=2;
 IF version<>2 THEN RAISE EXCEPTION 'Versión de sesión incorrecta'; END IF;
 IF NOT public.fn_seguridad_token_vigente(2,version,now()) OR public.fn_seguridad_token_vigente(2,0,now()) THEN RAISE EXCEPTION 'Validación JWT incorrecta'; END IF;
 IF NOT public.fn_rrhh_sesion_contractual_permitida(102,(dia-5)::timestamp AT TIME ZONE 'America/Lima') THEN RAISE EXCEPTION 'Renovación continua rompe cadena contractual'; END IF;
 BEGIN
  PERFORM public.fn_rrhh_registrar_contrato(1,20,'DETERMINADO',dia+15,dia+90,'Solapado');
  RAISE EXCEPTION 'Solapamiento permitido';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%CONTRATO_SOLAPADO%' THEN RAISE; END IF; END;
 PERFORM public.fn_rrhh_registrar_contrato(1,30,'DETERMINADO',dia-30,dia-2,'Regularización vencida');
 INSERT INTO public.seg_restricciones_acceso_manual VALUES(3,true);
 PERFORM public.fn_rrhh_registrar_contrato(1,30,'DETERMINADO',dia,dia+7,'Renovación con interrupción');
 IF (SELECT id_estado_usuario FROM public.seg_usuarios WHERE id_usuario=3)<>2 THEN RAISE EXCEPTION 'Se levantó un bloqueo manual'; END IF;
 IF public.fn_rrhh_sesion_contractual_permitida(103,(dia-3)::timestamp AT TIME ZONE 'America/Lima') THEN RAISE EXCEPTION 'Sesión de cadena anterior revivida'; END IF;
 PERFORM public.fn_rrhh_registrar_contrato(1,40,'INDETERMINADO',dia-10,NULL,'Regularización indeterminada');
 UPDATE public.rrhh_trabajadores SET id_estado_trabajador=4,fecha_cese=dia WHERE id_trabajador=40;
 UPDATE public.rrhh_trabajadores SET id_estado_trabajador=1,fecha_ingreso=dia,fecha_cese=NULL WHERE id_trabajador=40;
 IF public.fn_seguridad_acceso_laboral_permitido(104) THEN RAISE EXCEPTION 'Reincorporación reutilizó contrato terminado'; END IF;
 PERFORM public.fn_rrhh_registrar_contrato(1,40,'INDETERMINADO',dia,NULL,'Contrato tras reincorporación');
 IF NOT public.fn_seguridad_acceso_laboral_permitido(104) THEN RAISE EXCEPTION 'Nuevo contrato no vigente'; END IF;
 PERFORM rrhh_contratos_privado.notificar();PERFORM rrhh_contratos_privado.notificar();
 IF (SELECT count(*) FROM public.not_notificaciones WHERE clave_deduplicacion LIKE 'rrhh-contrato:%')<>2 THEN RAISE EXCEPTION 'Alertas duplicadas o faltantes'; END IF;
 CALL public.sp_listar_usuarios_seguridad(1,r,estado,mensaje);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r) x WHERE x->>'idUsuario'='2' AND x#>>'{contratoLaboral,estado}'='POR_VENCER') THEN RAISE EXCEPTION 'Vigencia no incluida en Usuarios'; END IF;
 IF has_schema_privilege('anon','rrhh_contratos_privado','USAGE') OR has_function_privilege('anon','public.fn_rrhh_registrar_contrato(bigint,bigint,text,date,date,text)','EXECUTE') THEN RAISE EXCEPTION 'Acceso público indebido'; END IF;
 BEGIN
  PERFORM public.fn_rrhh_registrar_contrato(2,20,'DETERMINADO',dia+31,dia+60,'Sin permiso');
  RAISE EXCEPTION 'Renovación no autorizada';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM NOT LIKE '%CONTRATO_DENEGADO%' THEN RAISE; END IF; END;
 RAISE NOTICE 'Vigencia contractual: pruebas PostgreSQL aprobadas';
END $$;
ROLLBACK;
