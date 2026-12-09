-- Bloque 4: resumen autorizado, jornadas semanales versionadas, asistencia y propuestas de descuento.
-- No genera remuneraciones, retenciones ni movimientos financieros.
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR','ASESOR_ACTIVAR','ASESOR_RECUPERAR','ASESOR_JORNADA','ASESOR_ASISTENCIA','ASESOR_JUSTIFICAR'));
CREATE OR REPLACE FUNCTION public.sp_asesores_resumen_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.view');
 RETURN jsonb_build_object('asesores',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.id_asesor) FROM public.sp_listar_asesores() a),'[]'::jsonb),
 'comisiones',public.sp_asesores_comisiones_listar_v3(p_actor));
END $$;
CREATE TABLE sgi_asesores_privado.jornadas (
 id_jornada bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 id_condicion bigint NOT NULL REFERENCES sgi_asesores_privado.condiciones_laborales(id_condicion),
 desde date NOT NULL,
 minutos integer[] NOT NULL CHECK(array_ndims(minutos)=1 AND array_lower(minutos,1)=1 AND array_length(minutos,1)=7 AND array_position(minutos,NULL) IS NULL AND 0<=ALL(minutos) AND 720>=ALL(minutos)),
 divisor_dias integer NOT NULL CHECK(divisor_dias BETWEEN 1 AND 31),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 10 AND 500),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id_asesor,desde)
);
CREATE TABLE sgi_asesores_privado.asistencias (
 id_asistencia bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 id_jornada bigint NOT NULL REFERENCES sgi_asesores_privado.jornadas(id_jornada),
 id_condicion bigint NOT NULL REFERENCES sgi_asesores_privado.condiciones_laborales(id_condicion),
 fecha date NOT NULL,
 minutos_programados integer NOT NULL CHECK(minutos_programados BETWEEN 1 AND 720),
 sueldo_base numeric(14,2) NOT NULL CHECK(sueldo_base>0),
 id_moneda integer NOT NULL REFERENCES public.cfg_monedas(id_moneda),
 divisor_dias integer NOT NULL CHECK(divisor_dias BETWEEN 1 AND 31),
 estado text NOT NULL CHECK(estado IN ('PRESENTE','FALTA_PENDIENTE','JUSTIFICADA','INJUSTIFICADA','EXCLUIDA')),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 5 AND 500),
 justificacion text,
 descuento_propuesto numeric(14,2) NOT NULL DEFAULT 0 CHECK(descuento_propuesto>=0),
 version integer NOT NULL DEFAULT 1 CHECK(version>0),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 actualizado_en timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id_asesor,fecha),
 CHECK((estado='INJUSTIFICADA' AND descuento_propuesto=round(sueldo_base/divisor_dias,2)) OR (estado<>'INJUSTIFICADA' AND descuento_propuesto=0))
);
CREATE TABLE sgi_asesores_privado.asistencia_eventos (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asistencia bigint NOT NULL REFERENCES sgi_asesores_privado.asistencias(id_asistencia),
 version integer NOT NULL,
 evento text NOT NULL,
 datos jsonb NOT NULL,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT now(),
 UNIQUE(id_asistencia,version)
);
ALTER TABLE sgi_asesores_privado.jornadas ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.asistencias ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.asistencia_eventos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.jornadas,sgi_asesores_privado.asistencias,sgi_asesores_privado.asistencia_eventos FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.sp_asesores_jornada_v1(p_actor bigint,p_asesor bigint,p_desde date,p_minutos integer[],p_divisor integer,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE c sgi_asesores_privado.condiciones_laborales%ROWTYPE; j bigint; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.sp_listar_asesores() WHERE id_asesor=p_asesor) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor no operativo.'; END IF;
 IF p_desde IS NULL OR p_desde<hoy OR p_minutos IS NULL OR array_ndims(p_minutos) IS DISTINCT FROM 1 OR array_lower(p_minutos,1) IS DISTINCT FROM 1 OR array_length(p_minutos,1) IS DISTINCT FROM 7 OR array_position(p_minutos,NULL) IS NOT NULL OR NOT (0<=ALL(p_minutos) AND 720>=ALL(p_minutos)) OR (SELECT sum(x) FROM unnest(p_minutos) x) NOT BETWEEN 1 AND 2880 OR p_divisor IS NULL OR p_divisor NOT BETWEEN 1 AND 31 OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Revise fecha, minutos, divisor y sustento.'; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=p_asesor AND desde<=p_desde ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|No existe condición laboral vigente en la fecha.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_asesor=p_asesor AND desde>=p_desde) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_asesor=p_asesor AND fecha>=p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|No puede modificar periodos registrados ni superponer vigencias.'; END IF;
 INSERT INTO sgi_asesores_privado.jornadas(id_asesor,id_condicion,desde,minutos,divisor_dias,motivo,actor) VALUES(p_asesor,c.id_condicion,p_desde,p_minutos,p_divisor,trim(p_motivo),p_actor) RETURNING id_jornada INTO j;
 RETURN jsonb_build_object('id',j);
END $$;

CREATE OR REPLACE FUNCTION public.sp_asesores_asistencia_registrar_v1(p_actor bigint,p_asesor bigint,p_fecha date,p_estado text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE c sgi_asesores_privado.condiciones_laborales%ROWTYPE; j sgi_asesores_privado.jornadas%ROWTYPE; a sgi_asesores_privado.asistencias%ROWTYPE; mins integer; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.com_asesores ca JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) WHERE ca.id_asesor=p_asesor AND t.codigo='INTERNO') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Solo asesores internos.'; END IF;
 IF p_fecha IS NULL OR p_fecha>hoy OR p_estado IS NULL OR p_estado NOT IN ('PRESENTE','FALTA_PENDIENTE','EXCLUIDA') OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 5 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha, estado o motivo inválido.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_asesor=p_asesor AND fecha=p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Ya existe asistencia para este día.'; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=p_asesor AND desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_asesor=p_asesor AND desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL OR j.id_jornada IS NULL OR j.id_condicion<>c.id_condicion THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Falta jornada de la condición laboral vigente.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.rrhh_trabajadores t WHERE t.id_trabajador=c.id_trabajador AND t.fecha_ingreso<=p_fecha AND (t.fecha_cese IS NULL OR t.fecha_cese>=p_fecha)) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Fecha fuera del vínculo laboral.'; END IF;
 mins:=j.minutos[extract(isodow FROM p_fecha)::integer];
 IF mins<=0 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Día de descanso; no corresponde registrar falta.'; END IF;
 IF p_estado<>'EXCLUIDA' AND EXISTS(SELECT 1 FROM public.rrhh_suspensiones_laborales s WHERE s.id_trabajador=c.id_trabajador AND s.fecha_aplicacion IS NOT NULL AND s.fecha_cancelacion IS NULL AND (s.fecha_inicio AT TIME ZONE 'America/Lima')::date<=p_fecha AND (s.fecha_fin AT TIME ZONE 'America/Lima')::date>=p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Día con suspensión; registrar como excluido si corresponde.'; END IF;
 INSERT INTO sgi_asesores_privado.asistencias(id_asesor,id_jornada,id_condicion,fecha,minutos_programados,sueldo_base,id_moneda,divisor_dias,estado,motivo,actor)
 VALUES(p_asesor,j.id_jornada,c.id_condicion,p_fecha,mins,c.sueldo_mensual,c.id_moneda,j.divisor_dias,p_estado,trim(p_motivo),p_actor) RETURNING * INTO a;
 INSERT INTO sgi_asesores_privado.asistencia_eventos(id_asistencia,version,evento,datos,actor) VALUES(a.id_asistencia,a.version,'REGISTRO',to_jsonb(a),p_actor);
 RETURN jsonb_build_object('id',a.id_asistencia,'estado',a.estado);
END $$;

CREATE OR REPLACE FUNCTION public.sp_asesores_asistencia_decidir_v1(p_actor bigint,p_asistencia bigint,p_version integer,p_estado text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a sgi_asesores_privado.asistencias%ROWTYPE; asesor bigint; evento text;
BEGIN
 SELECT id_asesor INTO asesor FROM sgi_asesores_privado.asistencias WHERE id_asistencia=p_asistencia;
 IF asesor IS NULL THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Registro inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',asesor);
 SELECT * INTO a FROM sgi_asesores_privado.asistencias WHERE id_asistencia=p_asistencia FOR UPDATE;
 IF p_version IS DISTINCT FROM a.version THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Registro modificado; actualice la consulta.'; END IF;
 IF p_estado IS NULL OR p_estado NOT IN ('PRESENTE','FALTA_PENDIENTE','JUSTIFICADA','INJUSTIFICADA','EXCLUIDA') OR p_estado=a.estado OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión o sustento inválido.'; END IF;
 IF p_estado IN ('JUSTIFICADA','INJUSTIFICADA') AND a.estado<>'FALTA_PENDIENTE' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Primero debe existir una falta pendiente de evaluación.'; END IF;
 evento:=CASE WHEN a.estado='FALTA_PENDIENTE' AND p_estado IN ('JUSTIFICADA','INJUSTIFICADA') THEN 'EVALUACION' ELSE 'RECTIFICACION' END;
 UPDATE sgi_asesores_privado.asistencias SET estado=p_estado,justificacion=trim(p_motivo),descuento_propuesto=CASE WHEN p_estado='INJUSTIFICADA' THEN round(sueldo_base/divisor_dias,2) ELSE 0 END,version=version+1,actor=p_actor,actualizado_en=now() WHERE id_asistencia=p_asistencia RETURNING * INTO a;
 INSERT INTO sgi_asesores_privado.asistencia_eventos(id_asistencia,version,evento,datos,actor) VALUES(a.id_asistencia,a.version,evento,to_jsonb(a),p_actor);
 RETURN jsonb_build_object('id',a.id_asistencia,'estado',a.estado,'descuentoPropuesto',a.descuento_propuesto);
END $$;

CREATE OR REPLACE FUNCTION public.sp_asesores_asistencia_listar_v1(p_actor bigint,p_desde date,p_hasta date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_desde IS NULL OR p_hasta IS NULL OR p_hasta<p_desde OR p_hasta-p_desde>92 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Rango máximo 93 días.'; END IF;
 RETURN jsonb_build_object(
 'asesores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre) FROM (
 SELECT a.id_asesor id,a.nombre_completo nombre,a.codigo, c.desde "condicionDesde", c.id_condicion "idCondicion",h.nombre horario,
 coalesce((SELECT jsonb_agg(jsonb_build_object('id',j.id_jornada,'desde',j.desde,'minutos',j.minutos,'divisor',j.divisor_dias,'idCondicion',j.id_condicion,'motivo',j.motivo,'responsable',sgi_asesores_privado.nombre_actor(j.actor)) ORDER BY j.desde DESC) FROM sgi_asesores_privado.jornadas j WHERE j.id_asesor=a.id_asesor),'[]'::jsonb) jornadas
 FROM public.sp_listar_asesores() a JOIN public.com_asesores ca USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
 LEFT JOIN LATERAL(SELECT * FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=a.id_asesor AND l.desde<=(now() AT TIME ZONE 'America/Lima')::date ORDER BY l.desde DESC LIMIT 1)c ON true
 LEFT JOIN public.rrhh_horarios h ON h.id_horario=c.id_horario WHERE t.codigo='INTERNO') x),'[]'::jsonb),
 'registros',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id DESC) FROM (
 SELECT a.id_asistencia id,a.id_asesor "idAsesor",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,a.fecha,a.estado,a.minutos_programados minutos,a.sueldo_base sueldo,trim(m.codigo) moneda,a.divisor_dias divisor,a.motivo,a.justificacion,a.descuento_propuesto descuento,a.version,sgi_asesores_privado.nombre_actor(a.actor) responsable,
 coalesce((SELECT jsonb_agg(jsonb_build_object('version',e.version,'evento',e.evento,'estado',e.datos->>'estado','motivo',coalesce(e.datos->>'justificacion',e.datos->>'motivo'),'descuento',e.datos->'descuento_propuesto','responsable',sgi_asesores_privado.nombre_actor(e.actor),'fecha',e.fecha) ORDER BY e.version) FROM sgi_asesores_privado.asistencia_eventos e WHERE e.id_asistencia=a.id_asistencia),'[]'::jsonb) historial
 FROM sgi_asesores_privado.asistencias a JOIN public.com_asesores ca USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=a.id_moneda WHERE a.fecha BETWEEN p_desde AND p_hasta) x),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_resumen_v1(bigint),public.sp_asesores_jornada_v1(bigint,bigint,date,integer[],integer,text),public.sp_asesores_asistencia_registrar_v1(bigint,bigint,date,text,text),public.sp_asesores_asistencia_decidir_v1(bigint,bigint,integer,text,text),public.sp_asesores_asistencia_listar_v1(bigint,date,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_resumen_v1(bigint),public.sp_asesores_jornada_v1(bigint,bigint,date,integer[],integer,text),public.sp_asesores_asistencia_registrar_v1(bigint,bigint,date,text,text),public.sp_asesores_asistencia_decidir_v1(bigint,bigint,integer,text,text),public.sp_asesores_asistencia_listar_v1(bigint,date,date) TO sigi_app_user,sgi_backend_user,service_role;
