
CREATE FUNCTION sgi_asesores_privado.exigir(a bigint,p text,w bigint DEFAULT NULL) RETURNS void LANGUAGE plpgsql AS $$ BEGIN IF NOT public.fn_usuario_tiene_permiso_seguridad(a,p) THEN RAISE EXCEPTION 'ASESOR_DENEGADO'; END IF; END $$;
CREATE FUNCTION sgi_asesores_privado.elegibilidad(p bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT jsonb_build_object('elegible',true,'fechaFirma',rrhh_contratos_privado.hoy(),'modalidad','CONTADO','precio',10000) $$;
-- Adaptador de alta mínimo: verifica el mismo punto de integración transaccional.
CREATE FUNCTION public.sp_rrhh_registrar_trabajador(p_id_actor bigint,p_datos jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE v_id_trabajador bigint; p_resultado jsonb;
BEGIN
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_horario,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES((p_datos->>'persona')::bigint,'QA-'||(p_datos->>'persona'),(p_datos->>'cargo')::bigint,(p_datos->>'horario')::bigint,(p_datos->>'vinculo')::integer,1,rrhh_contratos_privado.hoy()) RETURNING id_trabajador INTO v_id_trabajador;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro) VALUES(v_id_trabajador,'INDETERMINADO',rrhh_contratos_privado.hoy(),'Alta sintética',p_id_actor);
    p_resultado := JSONB_BUILD_OBJECT(
        'idTrabajador', v_id_trabajador,'ok',true);
 RETURN p_resultado;
END $$;
-- Los triggers de protección se representan explícitamente para verificar su reactivación.
CREATE FUNCTION sgi_asesores_privado.fixture_guard() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NEW; END $$;
CREATE TRIGGER trg_guard_asistencia_cerrada BEFORE UPDATE ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.fixture_guard();
CREATE TRIGGER trg_liq_asistencia AFTER UPDATE ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.fixture_guard();
CREATE TABLE sgi_asesores_privado.fin_operaciones(tipo text,origen bigint,estado text);
CREATE FUNCTION sgi_asesores_privado.anulacion_bloqueante(bigint) RETURNS bigint LANGUAGE sql AS $$ SELECT NULL::bigint $$;
CREATE FUNCTION sgi_asesores_privado.desembolso_comision(bigint) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"confirmado":0,"pendientes":0,"inconsistentes":0}'::jsonb $$;
CREATE FUNCTION sgi_asesores_privado.bono_resultado(b sgi_asesores_privado.bonos) RETURNS jsonb LANGUAGE sql AS $$ SELECT '{"cumple":false}'::jsonb $$;
