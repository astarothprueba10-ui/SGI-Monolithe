-- 335: transición estructural atómica, sin modificar condiciones históricas.
BEGIN;
CREATE FUNCTION sgi_asesores_privado.insertar_condicion_vinculo_rrhh(p_actor bigint,p_trabajador bigint,p_desde date,p_horario bigint,p_vinculo integer,p_motivo text,p_datos jsonb) RETURNS bigint
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
 DECLARE t public.rrhh_trabajadores%ROWTYPE; v text; cargo text; esquema text; monto numeric; moneda integer;
 c bigint; asesor bigint; j jsonb; mins integer[]; entradas integer[]; salidas integer[]; pausas integer[]; divisor integer;
 BEGIN
 SELECT * INTO STRICT t FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador;
 SELECT codigo INTO v FROM public.cfg_tipos_vinculo_laboral WHERE id_tipo_vinculo_laboral=p_vinculo;
 SELECT codigo INTO cargo FROM public.rrhh_cargos WHERE id_cargo=t.id_cargo;
 esquema:=p_datos->>'modalidad'; j:=p_datos->'jornada';
 IF jsonb_typeof(p_datos) IS DISTINCT FROM 'object' OR esquema IS NULL OR esquema NOT IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS')
 OR (esquema='SOLO_COMISION' AND (cargo IS DISTINCT FROM 'ASESOR_INMOBILIARIO' OR v IS DISTINCT FROM 'SERVICIOS'))
 OR (esquema='HONORARIOS_FIJOS' AND v IS DISTINCT FROM 'SERVICIOS')
 OR v IS NULL OR (esquema='SUELDO_FIJO' AND v NOT IN ('PLANILLA','PRACTICAS'))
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
 VALUES(asesor,p_trabajador,p_desde,monto,moneda,p_horario,p_vinculo,p_actor,trim(p_motivo),esquema) RETURNING id_condicion INTO c;
 IF esquema='SUELDO_FIJO' THEN
 INSERT INTO sgi_asesores_privado.jornadas(id_asesor,id_trabajador,id_condicion,desde,minutos,entradas,salidas,pausas,divisor_dias,motivo,actor,origen)
 VALUES(asesor,p_trabajador,c,p_desde,mins,entradas,salidas,pausas,divisor,trim(p_motivo),p_actor,'INDIVIDUAL');
 END IF;
 RETURN c;
 END $$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.insertar_condicion_rrhh(p_actor bigint,p_trabajador bigint,p_desde date,p_horario bigint,p_motivo text,p_datos jsonb) RETURNS bigint
 LANGUAGE sql SET search_path=pg_catalog,pg_temp AS $$
 SELECT sgi_asesores_privado.insertar_condicion_vinculo_rrhh(p_actor,p_trabajador,p_desde,p_horario,t.id_tipo_vinculo_laboral,p_motivo,p_datos)
 FROM public.rrhh_trabajadores t WHERE t.id_trabajador=p_trabajador
 $$;

-- La ficha solo puede adoptar una condición integral YA registrada y vigente.
-- No hay bandera de sesión que permita saltarse el bloqueo.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.proteger_ficha_economica_rrhh() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE c sgi_asesores_privado.condiciones_laborales%ROWTYPE;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales k WHERE k.id_trabajador=OLD.id_trabajador) THEN RETURN NEW; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales k WHERE k.id_trabajador=OLD.id_trabajador AND k.desde<=rrhh_contratos_privado.hoy() ORDER BY k.desde DESC,k.id_condicion DESC LIMIT 1;
 IF (NEW.id_horario IS DISTINCT FROM OLD.id_horario OR NEW.id_tipo_vinculo_laboral IS DISTINCT FROM OLD.id_tipo_vinculo_laboral)
 AND (c.id_condicion IS NULL OR c.desde<>rrhh_contratos_privado.hoy() OR c.esquema NOT IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS') OR NEW.id_horario IS DISTINCT FROM c.id_horario OR NEW.id_tipo_vinculo_laboral IS DISTINCT FROM c.id_tipo_vinculo)
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Utilice la transición económica del expediente.'; END IF;
 IF NEW.id_cargo IS DISTINCT FROM OLD.id_cargo AND EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales k WHERE k.id_trabajador=OLD.id_trabajador AND k.desde>=rrhh_contratos_privado.hoy() AND k.esquema='SOLO_COMISION')
 AND NOT EXISTS(SELECT 1 FROM public.rrhh_cargos ca WHERE ca.id_cargo=NEW.id_cargo AND ca.codigo='ASESOR_INMOBILIARIO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisionista requiere cargo comercial.'; END IF;
 IF c.esquema='SOLO_COMISION' AND NOT EXISTS(SELECT 1 FROM public.rrhh_cargos ca WHERE ca.id_cargo=NEW.id_cargo AND ca.codigo='ASESOR_INMOBILIARIO') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisionista requiere cargo comercial.'; END IF;
 RETURN NEW;
END $$;

CREATE FUNCTION public.sp_rrhh_transicion_laboral_v1(p_actor bigint,p_trabajador bigint,p_esperada bigint,p_desde date,p_horario bigint,p_vinculo integer,p_motivo text,p_datos jsonb) RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE t public.rrhh_trabajadores%ROWTYPE; anterior sgi_asesores_privado.condiciones_laborales%ROWTYPE;
 hoy date:=rrhh_contratos_privado.hoy(); asesor bigint; tipo text; nuevo bigint; esquema text:=p_datos->>'modalidad'; contrato bigint;
BEGIN
 IF p_trabajador IS NULL OR p_esperada IS NULL OR p_vinculo IS NULL OR p_desde IS DISTINCT FROM hoy OR length(trim(coalesce(p_motivo,''))) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Transición desde hoy, condición previa y sustento obligatorio.'; END IF;
 PERFORM sgi_asesores_privado.exigir_trabajador(p_actor,p_trabajador);
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.edit'),false) OR NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo='GERENCIA') THEN RAISE EXCEPTION 'ASESOR_DENEGADO|La transición requiere Gerencia con permiso laboral.'; END IF;
 -- Si existe ficha comercial, impedir firma/asignación concurrente mientras cambia la regla del día.
 IF EXISTS(SELECT 1 FROM public.com_asesores a JOIN public.rrhh_trabajadores w USING(id_persona) WHERE w.id_trabajador=p_trabajador) THEN
  LOCK TABLE public.ven_contratos,public.com_ventas_asesores IN SHARE MODE NOWAIT;
 END IF;
 SELECT a.id_asesor,ta.codigo INTO asesor,tipo FROM public.com_asesores a JOIN public.rrhh_trabajadores w USING(id_persona) JOIN public.cfg_tipos_asesor ta USING(id_tipo_asesor) WHERE w.id_trabajador=p_trabajador FOR UPDATE OF a;
 SELECT w.* INTO t FROM public.rrhh_trabajadores w JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador) WHERE w.id_trabajador=p_trabajador AND e.codigo='ACTIVO' AND e.activo FOR UPDATE OF w;
 IF NOT FOUND OR t.fecha_ingreso>hoy OR (t.fecha_cese IS NOT NULL AND t.fecha_cese<hoy) OR NOT rrhh_contratos_privado.vigente(p_trabajador,hoy) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Expediente o contrato no vigente.'; END IF;
 SELECT * INTO anterior FROM sgi_asesores_privado.condiciones_laborales WHERE id_trabajador=p_trabajador ORDER BY desde DESC,id_condicion DESC LIMIT 1;
 IF anterior.id_condicion IS DISTINCT FROM p_esperada OR anterior.desde>=hoy OR NOT EXISTS(SELECT 1 FROM public.cfg_monedas WHERE id_moneda=anterior.id_moneda AND trim(codigo)='PEN') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Condición desactualizada, futura, del mismo día o en otra moneda.'; END IF;
 IF anterior.esquema=esquema AND t.id_horario IS NOT DISTINCT FROM p_horario AND t.id_tipo_vinculo_laboral=p_vinculo THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Utilice nueva versión para un cambio exclusivamente económico.'; END IF;
 IF asesor IS NOT NULL AND tipo IS DISTINCT FROM 'INTERNO' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La ficha de asesor externo requiere revisión especializada.'; END IF;
 IF esquema='SOLO_COMISION' AND asesor IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Primero registre la ficha comercial del asesor.'; END IF;
 IF asesor IS NOT NULL AND EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN public.ven_contratos co USING(id_venta) WHERE va.id_asesor=asesor AND co.fecha_firma>=hoy) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Existen ventas firmadas desde hoy. Realice la transición otro día.'; END IF;
 IF t.id_tipo_vinculo_laboral IS DISTINCT FROM p_vinculo THEN
  SELECT id_contrato INTO contrato FROM rrhh_contratos_privado.contratos WHERE id_trabajador=p_trabajador AND fecha_inicio=hoy AND (fecha_fin IS NULL OR fecha_fin>=hoy) AND (fecha_terminacion IS NULL OR fecha_terminacion>hoy);
  IF contrato IS NULL OR (SELECT count(*) FROM rrhh_contratos_privado.contratos WHERE id_trabajador=p_trabajador AND fecha_inicio<=hoy AND (fecha_fin IS NULL OR fecha_fin>=hoy) AND (fecha_terminacion IS NULL OR fecha_terminacion>hoy))<>1 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El cambio de vínculo exige un nuevo contrato registrado con inicio hoy y sin superposición.'; END IF;
 END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_trabajador=p_trabajador AND desde>=hoy)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_trabajador=p_trabajador AND fecha>=hoy)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=p_trabajador AND fecha>=hoy)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.incidencias_laborales WHERE id_trabajador=p_trabajador AND fecha>=hoy)
 OR EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE (id_trabajador=p_trabajador OR id_asesor=asesor) AND hasta>=hoy AND estado<>'ANULADA')
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Existen jornadas, asistencias, incidencias o liquidaciones en el periodo afectado.'; END IF;
 nuevo:=sgi_asesores_privado.insertar_condicion_vinculo_rrhh(p_actor,p_trabajador,hoy,p_horario,p_vinculo,p_motivo,p_datos);
 UPDATE public.rrhh_trabajadores SET id_horario=p_horario,id_tipo_vinculo_laboral=p_vinculo WHERE id_trabajador=p_trabajador;
 RETURN jsonb_build_object('id',nuevo,'idTrabajador',p_trabajador,'desde',hoy,'idContratoNuevo',contrato);
EXCEPTION WHEN lock_not_available THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Hay operaciones comerciales en curso; vuelva a intentar.';
 WHEN invalid_text_representation OR numeric_value_out_of_range OR invalid_parameter_value OR check_violation OR foreign_key_violation THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Revise vínculo, modalidad, importe y jornada.';
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.insertar_condicion_vinculo_rrhh(bigint,bigint,date,bigint,integer,text,jsonb),sgi_asesores_privado.insertar_condicion_rrhh(bigint,bigint,date,bigint,text,jsonb) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_rrhh_transicion_laboral_v1(bigint,bigint,bigint,date,bigint,integer,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_rrhh_transicion_laboral_v1(bigint,bigint,bigint,date,bigint,integer,text,jsonb) TO sigi_app_user,sgi_backend_user;
COMMIT;
