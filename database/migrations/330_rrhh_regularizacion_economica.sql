-- 330: condiciones económicas de personal existente; sin importes por defecto ni retroactividad.
BEGIN;

CREATE FUNCTION sgi_asesores_privado.insertar_condicion_rrhh(p_actor bigint,p_trabajador bigint,p_desde date,p_horario bigint,p_motivo text,p_datos jsonb) RETURNS bigint
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE t public.rrhh_trabajadores%ROWTYPE; v text; cargo text; esquema text; monto numeric; moneda integer;
 c bigint; asesor bigint; j jsonb; mins integer[]; entradas integer[]; salidas integer[]; pausas integer[]; divisor integer;
 BEGIN
 SELECT * INTO STRICT t FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador;
 SELECT codigo INTO v FROM public.cfg_tipos_vinculo_laboral WHERE id_tipo_vinculo_laboral=t.id_tipo_vinculo_laboral;
 SELECT codigo INTO cargo FROM public.rrhh_cargos WHERE id_cargo=t.id_cargo;
 esquema:=p_datos->>'modalidad'; j:=p_datos->'jornada';
 IF jsonb_typeof(p_datos) IS DISTINCT FROM 'object' OR esquema IS NULL OR esquema NOT IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')
 OR (esquema='SOLO_COMISION' AND (cargo IS DISTINCT FROM 'ASESOR_INMOBILIARIO' OR v IS DISTINCT FROM 'SERVICIOS'))
 OR (esquema='HONORARIOS_FIJOS' AND v IS DISTINCT FROM 'SERVICIOS')
 OR (esquema='SUELDO_FIJO' AND v NOT IN ('PLANILLA','PRACTICAS'))
 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Modalidad económica incompatible con el vínculo.'; END IF;
 IF coalesce(p_datos->>'monto','') !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$' THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Importe inválido.'; END IF;
 monto:=(p_datos->>'monto')::numeric;
 IF (esquema='SOLO_COMISION' AND monto<>0) OR (esquema<>'SOLO_COMISION' AND monto<=0)
 OR (esquema='SUELDO_FIJO' AND (p_horario IS NULL OR jsonb_typeof(j) IS DISTINCT FROM 'object'))
 OR (esquema<>'SUELDO_FIJO' AND (p_horario IS NOT NULL OR coalesce(jsonb_typeof(j),'null')<>'null'))
 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Revisa remuneración, modalidad y jornada.'; END IF;
 IF esquema='SUELDO_FIJO' THEN
  IF NOT EXISTS(SELECT 1 FROM public.rrhh_horarios WHERE id_horario=p_horario AND activo) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Horario no habilitado.'; END IF;
  SELECT array_agg(x::integer ORDER BY n) INTO mins FROM jsonb_array_elements_text(j->'minutos') WITH ORDINALITY z(x,n);
  SELECT array_agg(x::integer ORDER BY n) INTO entradas FROM jsonb_array_elements_text(j->'entradas') WITH ORDINALITY z(x,n);
  SELECT array_agg(x::integer ORDER BY n) INTO salidas FROM jsonb_array_elements_text(j->'salidas') WITH ORDINALITY z(x,n);
  SELECT array_agg(x::integer ORDER BY n) INTO pausas FROM jsonb_array_elements_text(j->'pausas') WITH ORDINALITY z(x,n);
  divisor:=(j->>'divisor')::integer;
  IF divisor IS NULL OR divisor NOT BETWEEN 1 AND 31 OR sgi_asesores_privado.horario_jornada_valido(mins,entradas,salidas,pausas) IS DISTINCT FROM true
  THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Jornada semanal inválida.'; END IF;
 END IF;
 SELECT id_moneda INTO STRICT moneda FROM public.cfg_monedas WHERE trim(codigo)='PEN' AND activo;
 IF esquema='SUELDO_FIJO' THEN SELECT id_asesor INTO asesor FROM public.com_asesores WHERE id_persona=t.id_persona; END IF;
 INSERT INTO sgi_asesores_privado.condiciones_laborales(id_asesor,id_trabajador,desde,sueldo_mensual,id_moneda,id_horario,id_tipo_vinculo,generado_por,motivo,esquema)
 VALUES(asesor,p_trabajador,p_desde,monto,moneda,p_horario,t.id_tipo_vinculo_laboral,p_actor,trim(p_motivo),esquema) RETURNING id_condicion INTO c;
 IF esquema='SUELDO_FIJO' THEN
 INSERT INTO sgi_asesores_privado.jornadas(id_asesor,id_trabajador,id_condicion,desde,minutos,entradas,salidas,pausas,divisor_dias,motivo,actor,origen)
 VALUES(asesor,p_trabajador,c,p_desde,mins,entradas,salidas,pausas,divisor,trim(p_motivo),p_actor,'INDIVIDUAL');
 END IF;
 RETURN c;
 END $$;


CREATE OR REPLACE FUNCTION sgi_asesores_privado.alta_condicion_rrhh(p_actor bigint,p_trabajador bigint,p_datos jsonb) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE t public.rrhh_trabajadores%ROWTYPE;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.create'),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'advisors.labor_configure'),false) THEN
  RAISE EXCEPTION 'RRHH_DENEGADO|El alta económica requiere autorización laboral.';
 END IF;
 SELECT * INTO STRICT t FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador;
 BEGIN
  PERFORM sgi_asesores_privado.insertar_condicion_rrhh(p_actor,p_trabajador,t.fecha_ingreso,t.id_horario,'Condición inicial registrada en el alta',p_datos);
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM LIKE 'ASESOR_INVALIDO|%' THEN RAISE EXCEPTION 'RRHH_DATOS_INVALIDOS|Revise modalidad, importe y jornada.'; END IF;
  RAISE;
 END;
END $$;

-- Los consumidores legados no pueden añadir GENERAL sobre una modalidad integral.
-- Se conserva la edición del historial comercial anterior por su flujo especializado.
CREATE FUNCTION sgi_asesores_privado.proteger_condicion_integral() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=NEW.id_trabajador FOR UPDATE;
 IF NEW.esquema IN ('GENERAL','PERSONALIZADA') AND (
  NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=NEW.id_trabajador AND c.esquema IN ('GENERAL','PERSONALIZADA'))
  OR EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=NEW.id_trabajador AND c.esquema IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS'))
 ) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Utilice la remuneración del expediente laboral.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_condicion_integral_rrhh BEFORE INSERT ON sgi_asesores_privado.condiciones_laborales
 FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.proteger_condicion_integral();

-- La ficha no debe cambiar por separado la jornada o el vínculo de una condición integral.
CREATE FUNCTION sgi_asesores_privado.proteger_ficha_economica_rrhh() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 IF EXISTS(
  SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=OLD.id_trabajador
  AND c.esquema IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')
  AND (NEW.id_horario IS DISTINCT FROM OLD.id_horario OR NEW.id_tipo_vinculo_laboral IS DISTINCT FROM OLD.id_tipo_vinculo_laboral
   OR (c.esquema='SOLO_COMISION' AND NEW.id_cargo IS DISTINCT FROM OLD.id_cargo
    AND NOT EXISTS(SELECT 1 FROM public.rrhh_cargos ca WHERE ca.id_cargo=NEW.id_cargo AND ca.codigo='ASESOR_INMOBILIARIO')))
 ) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El horario, vínculo o modalidad requieren revisión económica del expediente.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_ficha_economica_rrhh BEFORE UPDATE OF id_horario,id_tipo_vinculo_laboral,id_cargo ON public.rrhh_trabajadores
 FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.proteger_ficha_economica_rrhh();

CREATE FUNCTION public.sp_rrhh_remuneraciones_listar_v1(p_actor bigint) RETURNS jsonb
 LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE hoy date:=rrhh_contratos_privado.hoy();
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,NULL);
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.view'),false) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Sin permiso de expediente.'; END IF;
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre,x."idTrabajador") FROM (
  SELECT t.id_trabajador "idTrabajador",t.codigo,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,
   ca.codigo cargo,v.codigo vinculo,t.id_horario "idHorario",rrhh_contratos_privado.vigente(t.id_trabajador,hoy) "contratoVigente",
   (t.id_persona<>(SELECT u.id_persona FROM public.seg_usuarios u WHERE u.id_usuario=p_actor)) "otroTrabajador",
   coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id_condicion,'desde',c.desde,'modalidad',c.esquema,'monto',c.sueldo_mensual,'moneda',trim(m.codigo),'idHorario',c.id_horario,'motivo',c.motivo,'responsable',concat_ws(' ',rp.nombres,rp.apellido_paterno,rp.apellido_materno)) ORDER BY c.desde DESC,c.id_condicion DESC)
    FROM sgi_asesores_privado.condiciones_laborales c JOIN public.cfg_monedas m USING(id_moneda)
    LEFT JOIN public.seg_usuarios ru ON ru.id_usuario=c.generado_por LEFT JOIN public.core_personas rp ON rp.id_persona=ru.id_persona
    WHERE c.id_trabajador=t.id_trabajador),'[]'::jsonb) historial
  FROM public.rrhh_trabajadores t JOIN public.core_personas p USING(id_persona)
  JOIN public.rrhh_cargos ca USING(id_cargo) JOIN public.cfg_tipos_vinculo_laboral v USING(id_tipo_vinculo_laboral)
  JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador)
  WHERE e.codigo='ACTIVO' AND e.activo AND t.fecha_ingreso<=hoy AND (t.fecha_cese IS NULL OR t.fecha_cese>=hoy)
 ) x),'[]'::jsonb);
END $$;

CREATE FUNCTION public.sp_rrhh_remuneracion_version_v1(p_actor bigint,p_trabajador bigint,p_esperada bigint,p_desde date,p_horario bigint,p_motivo text,p_datos jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE t public.rrhh_trabajadores%ROWTYPE; anterior sgi_asesores_privado.condiciones_laborales%ROWTYPE;
 hoy date:=rrhh_contratos_privado.hoy(); nuevo bigint; asesor bigint; modalidad text:=p_datos->>'modalidad';
BEGIN
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.edit'),false) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Sin permiso de edición laboral.'; END IF;
 IF p_trabajador IS NULL OR p_desde IS NULL OR p_desde<hoy OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN
  RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha o sustento inválido.';
 END IF;
 -- Mismo orden de bloqueo que el flujo comercial anterior.
 SELECT a.id_asesor INTO asesor FROM public.com_asesores a JOIN public.rrhh_trabajadores w USING(id_persona)
  WHERE w.id_trabajador=p_trabajador FOR UPDATE OF a;
 SELECT w.* INTO t FROM public.rrhh_trabajadores w JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador)
  WHERE w.id_trabajador=p_trabajador AND e.codigo='ACTIVO' AND e.activo FOR UPDATE OF w;
 IF NOT FOUND OR t.fecha_ingreso>p_desde OR (t.fecha_cese IS NOT NULL AND t.fecha_cese<p_desde)
 OR rrhh_contratos_privado.vigente(p_trabajador,p_desde) IS DISTINCT FROM true THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Expediente o contrato no vigente.'; END IF;
 SELECT * INTO anterior FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=p_trabajador ORDER BY desde DESC,id_condicion DESC LIMIT 1;
 IF anterior.id_condicion IS DISTINCT FROM p_esperada THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La condición cambió; actualice.'; END IF;
 IF anterior.id_condicion IS NULL THEN
  IF p_desde<>hoy THEN RAISE EXCEPTION 'ASESOR_INVALIDO|La regularización inicial tiene vigencia de hoy.'; END IF;
 ELSE
  IF anterior.esquema IN ('GENERAL','PERSONALIZADA') OR modalidad IS DISTINCT FROM anterior.esquema
   OR p_horario IS DISTINCT FROM anterior.id_horario OR p_horario IS DISTINCT FROM t.id_horario
   OR p_desde<=anterior.desde OR NOT EXISTS(SELECT 1 FROM public.cfg_monedas WHERE id_moneda=anterior.id_moneda AND trim(codigo)='PEN')
  THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Conserve modalidad y horario de ficha; transición histórica requiere revisión.'; END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador AND desde>=p_desde)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha>=p_desde)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha>=p_desde)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_asesor=asesor AND hasta>=p_desde AND estado<>'ANULADA')
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Existen jornadas, marcaciones o liquidaciones en el periodo afectado.'; END IF;
 IF anterior.id_condicion IS NULL AND t.id_horario IS DISTINCT FROM p_horario THEN
  UPDATE public.rrhh_trabajadores SET id_horario=p_horario WHERE id_trabajador=p_trabajador;
 END IF;
 nuevo:=sgi_asesores_privado.insertar_condicion_rrhh(p_actor,p_trabajador,p_desde,p_horario,p_motivo,p_datos);
 RETURN jsonb_build_object('id',nuevo,'idTrabajador',p_trabajador,'desde',p_desde);
EXCEPTION WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_parameter_value OR check_violation OR foreign_key_violation THEN
 RAISE EXCEPTION 'ASESOR_INVALIDO|Revise importe, jornada y modalidad.';
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.insertar_condicion_rrhh(bigint,bigint,date,bigint,text,jsonb),sgi_asesores_privado.proteger_condicion_integral(),sgi_asesores_privado.proteger_ficha_economica_rrhh() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_rrhh_remuneraciones_listar_v1(bigint),public.sp_rrhh_remuneracion_version_v1(bigint,bigint,bigint,date,bigint,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_remuneraciones_listar_v1(bigint),public.sp_rrhh_remuneracion_version_v1(bigint,bigint,bigint,date,bigint,text,jsonb) TO sigi_app_user,sgi_backend_user,service_role;
COMMIT;
