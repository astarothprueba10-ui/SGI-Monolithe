-- Validación de evidencia presencial, sin descuentos ni cambios automáticos.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.mi_asesor_asistencia(p_actor bigint)
 RETURNS bigint
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE a bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.attendance_self');
 IF NOT EXISTS(SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r USING(id_rol) WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo AND r.codigo='ASESOR') THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Rol ASESOR vigente requerido.'; END IF;
 SELECT ca.id_asesor INTO STRICT a FROM public.seg_usuarios u JOIN public.com_asesores ca USING(id_persona) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) JOIN public.sp_listar_asesores() o ON o.id_asesor=ca.id_asesor WHERE u.id_usuario=p_actor AND t.codigo='INTERNO';
 RETURN a;
EXCEPTION WHEN NO_DATA_FOUND OR TOO_MANY_ROWS THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Solo asesor interno operativo con identidad única.';
END $function$
;
CREATE OR REPLACE FUNCTION public.sp_asesores_control_marcaciones_v1(p_actor bigint, p_fecha date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_fecha IS NULL OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha inválida.'; END IF;
 RETURN jsonb_build_object('sedes',coalesce((SELECT jsonb_agg(to_jsonb(s) ORDER BY s.nombre) FROM sgi_asesores_privado.sedes_asistencia s),'[]'),'marcaciones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id,'idAsesor',m.id_asesor,'asesor',concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno),'fecha',m.fecha,'tipo',m.tipo,'hora',m.hora,'sede',s.nombre,'distancia',m.distancia,'precision',m.precision_m,'estadoOficial',aof.estado,'minutosProgramados',j.minutos[extract(isodow FROM m.fecha)::integer]) ORDER BY m.hora DESC) FROM sgi_asesores_privado.marcaciones_asistencia m JOIN public.com_asesores a USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN sgi_asesores_privado.sedes_asistencia s ON s.id=m.id_sede JOIN sgi_asesores_privado.jornadas j ON j.id_jornada=m.id_jornada LEFT JOIN sgi_asesores_privado.asistencias aof ON aof.id_asesor=m.id_asesor AND aof.fecha=m.fecha WHERE m.fecha=p_fecha),'[]'));
END $function$
;
CREATE TABLE sgi_asesores_privado.marcaciones_validaciones(
 id_asistencia bigint PRIMARY KEY REFERENCES sgi_asesores_privado.asistencias(id_asistencia),entrada bigint NOT NULL UNIQUE REFERENCES sgi_asesores_privado.marcaciones_asistencia(id),salida bigint NOT NULL UNIQUE REFERENCES sgi_asesores_privado.marcaciones_asistencia(id),actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),fecha timestamptz NOT NULL DEFAULT now());
ALTER TABLE sgi_asesores_privado.marcaciones_validaciones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.marcaciones_validaciones FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.sp_asesores_validar_marcaciones_v1(p_actor bigint,p_asesor bigint,p_fecha date,p_estado text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE ent sgi_asesores_privado.marcaciones_asistencia%ROWTYPE; sal sgi_asesores_privado.marcaciones_asistencia%ROWTYPE; res jsonb; j sgi_asesores_privado.jornadas%ROWTYPE; motivo text;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 IF p_estado IS DISTINCT FROM 'PRESENTE' OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 350 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento de presencia requerido.'; END IF;
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 SELECT * INTO ent FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=p_asesor AND fecha=p_fecha AND tipo='ENTRADA';
 SELECT * INTO sal FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=p_asesor AND fecha=p_fecha AND tipo='SALIDA';
 IF ent.id IS NULL OR sal.id IS NULL OR sal.hora<=ent.hora OR ent.id_jornada<>sal.id_jornada OR ent.id_condicion<>sal.id_condicion THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Se requiere entrada y salida compatibles.'; END IF;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_asesor=p_asesor AND desde<=p_fecha ORDER BY desde DESC LIMIT 1;
 IF j.id_jornada IS DISTINCT FROM ent.id_jornada THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La jornada cambió; requiere revisión manual.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_asesor=p_asesor AND fecha=p_fecha) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Ya existe un registro administrativo; rectifique si corresponde.'; END IF;
 motivo:='Marcaciones QR/GPS #'||ent.id||' y #'||sal.id||'. '||trim(p_motivo);
 res:=public.sp_asesores_asistencia_registrar_v1(p_actor,p_asesor,p_fecha,'PRESENTE',motivo);
 INSERT INTO sgi_asesores_privado.marcaciones_validaciones(id_asistencia,entrada,salida,actor) VALUES((res->>'id')::bigint,ent.id,sal.id,p_actor);
 RETURN res;
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_validar_marcaciones_v1(bigint,bigint,date,text,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_validar_marcaciones_v1(bigint,bigint,date,text,text) TO sigi_app_user,sgi_backend_user,service_role;
