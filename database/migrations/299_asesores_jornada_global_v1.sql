-- Configuración masiva atómica, con excepciones individuales protegidas.
ALTER TABLE sgi_asesores_privado.jornadas
 ADD COLUMN origen text NOT NULL DEFAULT 'INDIVIDUAL' CHECK (origen IN ('GLOBAL','INDIVIDUAL'));
CREATE TABLE sgi_asesores_privado.jornadas_revisiones (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_jornada bigint NOT NULL REFERENCES sgi_asesores_privado.jornadas(id_jornada),
 datos jsonb NOT NULL, actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE sgi_asesores_privado.jornadas_revisiones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.jornadas_revisiones FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.sp_asesores_jornada_v2(p_actor bigint,p_asesor bigint,p_desde date,p_minutos integer[],p_entradas integer[],p_salidas integer[],p_pausas integer[],p_divisor integer,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE res jsonb; j sgi_asesores_privado.jornadas%ROWTYPE; c sgi_asesores_privado.condiciones_laborales%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 IF p_desde IS NULL OR p_desde<(now() AT TIME ZONE 'America/Lima')::date OR p_divisor IS NULL OR p_divisor NOT BETWEEN 1 AND 31 OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 OR NOT sgi_asesores_privado.horario_jornada_valido(p_minutos,p_entradas,p_salidas,p_pausas) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Revise vigencia, horario, divisor y sustento.'; END IF;
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.sp_listar_asesores() WHERE id_asesor=p_asesor) OR NOT EXISTS(SELECT 1 FROM public.com_asesores a JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) WHERE a.id_asesor=p_asesor AND t.codigo='INTERNO') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor interno no operativo.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.marcaciones_asistencia WHERE id_asesor=p_asesor AND fecha>=p_desde) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_asesor=p_asesor AND fecha>=p_desde) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.jornadas WHERE id_asesor=p_asesor AND desde>p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El asesor % tiene marcaciones, asistencia o jornadas futuras; no se modificó el horario.',p_asesor; END IF;
 SELECT * INTO c FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=p_asesor AND desde<=p_desde ORDER BY desde DESC LIMIT 1;
 IF c.id_condicion IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El asesor % no tiene condición laboral vigente.',p_asesor; END IF;
 SELECT * INTO j FROM sgi_asesores_privado.jornadas WHERE id_asesor=p_asesor AND desde=p_desde;
 IF j.id_jornada IS NOT NULL THEN
  -- Solo la misma vigencia sin evidencias puede rectificarse; se conserva la imagen anterior.
  INSERT INTO sgi_asesores_privado.jornadas_revisiones(id_jornada,datos,actor) VALUES(j.id_jornada,to_jsonb(j),p_actor);
  UPDATE sgi_asesores_privado.jornadas SET id_condicion=c.id_condicion,minutos=p_minutos,entradas=p_entradas,salidas=p_salidas,pausas=p_pausas,divisor_dias=p_divisor,motivo=trim(p_motivo),actor=p_actor,origen='INDIVIDUAL' WHERE id_jornada=j.id_jornada;
  RETURN jsonb_build_object('id',j.id_jornada);
 END IF;
 res:=public.sp_asesores_jornada_v1(p_actor,p_asesor,p_desde,p_minutos,p_divisor,p_motivo);
 UPDATE sgi_asesores_privado.jornadas SET entradas=p_entradas,salidas=p_salidas,pausas=p_pausas WHERE id_jornada=(res->>'id')::bigint;
 RETURN res;
END $$;

CREATE FUNCTION public.sp_asesores_jornada_global_v1(p_actor bigint,p_asesores bigint[],p_desde date,p_minutos integer[],p_entradas integer[],p_salidas integer[],p_pausas integer[],p_divisor integer,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint; res jsonb; anterior text; cantidad integer:=0;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_asesores IS NULL OR array_ndims(p_asesores) IS DISTINCT FROM 1 OR array_lower(p_asesores,1) IS DISTINCT FROM 1 OR cardinality(p_asesores) NOT BETWEEN 1 AND 500 OR array_position(p_asesores,NULL) IS NOT NULL OR NOT(0<ALL(p_asesores)) OR (SELECT count(DISTINCT x) FROM unnest(p_asesores) x)<>cardinality(p_asesores) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Selecciona entre 1 y 500 asesores internos sin duplicados.'; END IF;
 -- Orden fijo de bloqueos; la llamada es una única transacción.
 FOR a IN SELECT x FROM unnest(p_asesores) x ORDER BY x LOOP
  PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',a);
  PERFORM 1 FROM public.com_asesores WHERE id_asesor=a FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor % inexistente.',a; END IF;
  SELECT origen INTO anterior FROM sgi_asesores_privado.jornadas WHERE id_asesor=a AND desde<=p_desde ORDER BY desde DESC LIMIT 1;
  IF anterior='INDIVIDUAL' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El asesor % tiene un horario individual protegido. Actualiza la selección.',a; END IF;
  res:=public.sp_asesores_jornada_v2(p_actor,a,p_desde,p_minutos,p_entradas,p_salidas,p_pausas,p_divisor,p_motivo);
  UPDATE sgi_asesores_privado.jornadas SET origen='GLOBAL' WHERE id_jornada=(res->>'id')::bigint;
  cantidad:=cantidad+1;
 END LOOP;
 RETURN jsonb_build_object('cantidad',cantidad);
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_jornada_global_v1(bigint,bigint[],date,integer[],integer[],integer[],integer[],integer,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_jornada_global_v1(bigint,bigint[],date,integer[],integer[],integer[],integer[],integer,text) TO sigi_app_user,sgi_backend_user,service_role;
CREATE OR REPLACE FUNCTION public.sp_asesores_asistencia_listar_v1(p_actor bigint,p_desde date,p_hasta date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 IF p_desde IS NULL OR p_hasta IS NULL OR p_hasta<p_desde OR p_hasta-p_desde>92 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Rango máximo 93 días.'; END IF;
 RETURN jsonb_build_object(
 'asesores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre) FROM (
 SELECT a.id_asesor id,a.nombre_completo nombre,a.codigo, c.desde "condicionDesde", c.id_condicion "idCondicion",h.nombre horario,
 coalesce((SELECT jsonb_agg(jsonb_build_object('id',j.id_jornada,'desde',j.desde,'minutos',j.minutos,'entradas',j.entradas,'salidas',j.salidas,'pausas',j.pausas,'origen',j.origen,'revisiones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id,'fecha',r.fecha,'responsable',sgi_asesores_privado.nombre_actor(r.actor),'datos',r.datos) ORDER BY r.id DESC) FROM sgi_asesores_privado.jornadas_revisiones r WHERE r.id_jornada=j.id_jornada),'[]'::jsonb),'divisor',j.divisor_dias,'idCondicion',j.id_condicion,'motivo',j.motivo,'responsable',sgi_asesores_privado.nombre_actor(j.actor)) ORDER BY j.desde DESC) FROM sgi_asesores_privado.jornadas j WHERE j.id_asesor=a.id_asesor),'[]'::jsonb) jornadas
 FROM public.sp_listar_asesores() a JOIN public.com_asesores ca USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
 LEFT JOIN LATERAL(SELECT * FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=a.id_asesor AND l.desde<=(now() AT TIME ZONE 'America/Lima')::date ORDER BY l.desde DESC LIMIT 1)c ON true
 LEFT JOIN public.rrhh_horarios h ON h.id_horario=c.id_horario WHERE t.codigo='INTERNO') x),'[]'::jsonb),
 'registros',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.fecha DESC,x.id DESC) FROM (
 SELECT a.id_asistencia id,a.id_asesor "idAsesor",concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) asesor,a.fecha,a.estado,a.minutos_programados minutos,a.sueldo_base sueldo,trim(m.codigo) moneda,a.divisor_dias divisor,a.motivo,a.justificacion,a.descuento_propuesto descuento,a.version,sgi_asesores_privado.nombre_actor(a.actor) responsable,
 coalesce((SELECT jsonb_agg(jsonb_build_object('version',e.version,'evento',e.evento,'estado',e.datos->>'estado','motivo',coalesce(e.datos->>'justificacion',e.datos->>'motivo'),'descuento',e.datos->'descuento_propuesto','responsable',sgi_asesores_privado.nombre_actor(e.actor),'fecha',e.fecha) ORDER BY e.version) FROM sgi_asesores_privado.asistencia_eventos e WHERE e.id_asistencia=a.id_asistencia),'[]'::jsonb) historial
 FROM sgi_asesores_privado.asistencias a JOIN public.com_asesores ca USING(id_asesor) JOIN public.core_personas p USING(id_persona) JOIN public.cfg_monedas m ON m.id_moneda=a.id_moneda WHERE a.fecha BETWEEN p_desde AND p_hasta) x),'[]'::jsonb));
END $$;
