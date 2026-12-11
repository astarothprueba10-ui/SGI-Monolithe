BEGIN;
DO $$
DECLARE dia date:=rrhh_contratos_privado.hoy(); total bigint; r jsonb; estado varchar; mensaje varchar;
BEGIN
 SELECT count(*) INTO total FROM rrhh_contratos_privado.contratos;
 IF total<>3 OR EXISTS(SELECT 1 FROM rrhh_contratos_privado.contratos WHERE fecha_inicio<>dia-30) THEN RAISE EXCEPTION 'Se alteraron contratos históricos'; END IF;
 BEGIN
  UPDATE public.rrhh_trabajadores SET requiere_vigencia_contractual=false WHERE id_trabajador=20;
  RAISE EXCEPTION 'Se permitió excepción temporal';
 EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN
  PERFORM rrhh_contratos_privado.validar('DETERMINADO',dia-1,dia+10,'Retroactivo');
  RAISE EXCEPTION 'Inicio pasado permitido';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'CONTRATO_FECHA_PASADA' THEN RAISE; END IF; END;
 BEGIN
  PERFORM rrhh_contratos_privado.validar('DETERMINADO',dia-10,dia-1,'Vencido');
  RAISE EXCEPTION 'Vencimiento pasado permitido';
 EXCEPTION WHEN OTHERS THEN IF SQLERRM<>'CONTRATO_FECHA_PASADA' THEN RAISE; END IF; END;
 PERFORM rrhh_contratos_privado.validar('DETERMINADO',dia,dia,'Inclusivo');
 PERFORM rrhh_contratos_privado.validar('INDETERMINADO',dia,NULL,'Indefinido');
 PERFORM public.fn_rrhh_registrar_contrato(1,20,'DETERMINADO',dia+31,dia+60,'Renovación consecutiva');
 IF NOT public.fn_seguridad_acceso_laboral_permitido(102) THEN RAISE EXCEPTION 'Se perdió acceso vigente'; END IF;
 CALL public.sp_rrhh_registrar_trabajador(1,jsonb_build_object('informacionPersonal',jsonb_build_object('idPersona',105),'informacionLaboral',jsonb_build_object('fechaIngreso',dia-1),'contratoLaboral',jsonb_build_object('modalidad','DETERMINADO','fechaFin',dia+10)),r,estado,mensaje);
 IF estado<>'DATOS_INVALIDOS' OR EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_persona=105) THEN RAISE EXCEPTION 'Alta retroactiva permitida'; END IF;
 RAISE NOTICE 'Cierre de regularización y fechas futuras: OK';
END $$;
ROLLBACK;
