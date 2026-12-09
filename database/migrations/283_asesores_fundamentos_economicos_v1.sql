-- Bloque 1: configuración aditiva. No genera comisiones, liquidaciones ni egresos.
CREATE SCHEMA IF NOT EXISTS sgi_asesores_privado;
REVOKE ALL ON SCHEMA sgi_asesores_privado FROM PUBLIC,anon,authenticated;
CREATE TABLE IF NOT EXISTS sgi_asesores_privado.politicas (
 id_politica bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 desde date UNIQUE,
 tasa_contado numeric(7,4) NOT NULL CHECK(tasa_contado BETWEEN 0 AND 100),
 tasa_financiada numeric(7,4) NOT NULL CHECK(tasa_financiada BETWEEN 0 AND 100),
 base_calculo text NOT NULL DEFAULT 'PRECIO_FINAL_SIN_INTERESES' CHECK(base_calculo='PRECIO_FINAL_SIN_INTERESES'),
 elegibilidad_financiada text NOT NULL DEFAULT 'INICIAL_CONCILIADA_CONTRATO_FIRMADO' CHECK(elegibilidad_financiada='INICIAL_CONCILIADA_CONTRATO_FIRMADO'),
 periodicidad text NOT NULL DEFAULT 'QUINCENAL' CHECK(periodicidad='QUINCENAL'),
 generado_por bigint REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 5 AND 500)
);
CREATE UNIQUE INDEX IF NOT EXISTS politicas_borrador_unico ON sgi_asesores_privado.politicas((desde IS NULL)) WHERE desde IS NULL;
INSERT INTO sgi_asesores_privado.politicas(desde,tasa_contado,tasa_financiada,motivo)
SELECT NULL,3,2,'Política inicial aprobada para diseño; sin vigencia operativa.'
WHERE NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas WHERE desde IS NULL);
CREATE TABLE IF NOT EXISTS sgi_asesores_privado.condiciones_laborales (
 id_condicion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 id_trabajador bigint NOT NULL REFERENCES public.rrhh_trabajadores(id_trabajador),
 desde date NOT NULL,
 sueldo_mensual numeric(14,2) NOT NULL CHECK(sueldo_mensual>0),
 id_moneda integer NOT NULL REFERENCES public.cfg_monedas(id_moneda),
 id_horario bigint NOT NULL REFERENCES public.rrhh_horarios(id_horario),
 id_tipo_vinculo integer NOT NULL REFERENCES public.cfg_tipos_vinculo_laboral(id_tipo_vinculo_laboral),
 generado_por bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 5 AND 500),
 UNIQUE(id_asesor,desde)
);
CREATE TABLE IF NOT EXISTS sgi_asesores_privado.condiciones_externas (
 id_condicion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 desde date NOT NULL,
 tasa_contado numeric(7,4) NOT NULL CHECK(tasa_contado BETWEEN 0 AND 100),
 tasa_financiada numeric(7,4) NOT NULL CHECK(tasa_financiada BETWEEN 0 AND 100),
 generado_por bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 5 AND 500),
 UNIQUE(id_asesor,desde)
);
-- Alta explícita de un externo, sin inventar un vínculo laboral ni habilitar ventas todavía.
CREATE TABLE IF NOT EXISTS sgi_asesores_privado.altas_externas (
 id_asesor bigint PRIMARY KEY REFERENCES public.com_asesores(id_asesor),
 registrado_por bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 5 AND 500)
);
ALTER TABLE sgi_asesores_privado.politicas ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.condiciones_laborales ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.condiciones_externas ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.altas_externas ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON ALL TABLES IN SCHEMA sgi_asesores_privado FROM PUBLIC,anon,authenticated;
INSERT INTO public.seg_permisos(codigo,modulo,recurso,accion,nombre,descripcion)
VALUES ('advisors.conditions_view','advisors','conditions','view','Consultar condiciones económicas','Consulta restringida de condiciones y políticas'),
('advisors.labor_configure','advisors','conditions','labor_configure','Configurar condiciones laborales','Crear versiones de sueldo y jornada'),
('advisors.commercial_configure','advisors','conditions','commercial_configure','Configurar políticas comerciales','Crear versiones de tasas y altas externas')
ON CONFLICT(codigo) DO NOTHING;
INSERT INTO public.seg_roles_permisos(id_rol,id_permiso)
SELECT r.id_rol,p.id_permiso FROM public.seg_roles r CROSS JOIN public.seg_permisos p
WHERE r.activo AND ((r.codigo IN ('RRHH','GERENCIA') AND p.codigo IN ('advisors.conditions_view','advisors.labor_configure'))
 OR (r.codigo='GERENCIA' AND p.codigo='advisors.commercial_configure'))
ON CONFLICT(id_rol,id_permiso) DO NOTHING;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.exigir(p_actor bigint,p_permiso varchar,p_asesor bigint DEFAULT NULL) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 IF NOT public.fn_usuario_tiene_permiso_seguridad(p_actor,p_permiso) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|Permiso vigente requerido.'; END IF;
 -- Un titular con roles acumulados no puede configurar sus propias condiciones.
 IF p_asesor IS NOT NULL AND EXISTS(SELECT 1 FROM public.com_asesores a JOIN public.seg_usuarios u USING(id_persona) WHERE a.id_asesor=p_asesor AND u.id_usuario=p_actor)
 THEN RAISE EXCEPTION 'ASESOR_DENEGADO|No puede modificar sus propias condiciones.'; END IF;
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.exigir(bigint,varchar,bigint) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.fecha_valida(p_desde date,p_motivo text) RETURNS void
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO 'pg_catalog','pg_temp' AS $$
BEGIN
 IF p_desde IS NULL OR p_desde<(now() AT TIME ZONE 'America/Lima')::date OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 5 AND 500
 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Fecha de vigencia o motivo no válido.'; END IF;
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.fecha_valida(date,text) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.sp_asesores_fundamentos_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.conditions_view');
 RETURN jsonb_build_object('motorHabilitado',false,
 'politicas',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.desde DESC NULLS LAST) FROM (
 SELECT id_politica id,desde,tasa_contado "tasaContado",tasa_financiada "tasaFinanciada",motivo,creado_en "creadoEn",generado_por "actor" FROM sgi_asesores_privado.politicas) x),'[]'::jsonb),
 'horarios',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id_horario,'nombre',h.nombre) ORDER BY h.nombre) FROM public.rrhh_horarios h WHERE h.activo),'[]'::jsonb),
 'monedas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id_moneda,'nombre',trim(m.codigo)) ORDER BY m.codigo) FROM public.cfg_monedas m WHERE m.activo),'[]'::jsonb),
 'asesores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre) FROM (
 SELECT a.id_asesor id,a.codigo,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,t.codigo tipo,
 (o.id_asesor IS NOT NULL) operativo,(ex.id_asesor IS NOT NULL) "externoRegistrado",
 tr.id_trabajador "idTrabajador",tr.id_horario "horarioActual",tr.id_tipo_vinculo_laboral "vinculoActual",
 coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.desde DESC) FROM (
 SELECT c.id_condicion id,c.desde,c.sueldo_mensual sueldo,c.id_moneda "idMoneda",c.id_horario "idHorario",c.id_tipo_vinculo "idVinculo",h.nombre horario,trim(m.codigo) moneda,c.motivo,c.generado_por actor,c.creado_en "creadoEn",
 lead(c.desde) OVER(ORDER BY c.desde)-1 hasta FROM sgi_asesores_privado.condiciones_laborales c JOIN public.rrhh_horarios h USING(id_horario) JOIN public.cfg_monedas m USING(id_moneda) WHERE c.id_asesor=a.id_asesor) l),'[]'::jsonb) laborales,
 coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.desde DESC) FROM (
 SELECT e.id_condicion id,e.desde,e.tasa_contado "tasaContado",e.tasa_financiada "tasaFinanciada",e.motivo,e.generado_por actor,e.creado_en "creadoEn",lead(e.desde) OVER(ORDER BY e.desde)-1 hasta
 FROM sgi_asesores_privado.condiciones_externas e WHERE e.id_asesor=a.id_asesor) c),'[]'::jsonb) comerciales
 FROM public.com_asesores a JOIN public.core_personas p USING(id_persona) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
 LEFT JOIN public.sp_listar_asesores() o USING(id_asesor)
 LEFT JOIN sgi_asesores_privado.altas_externas ex USING(id_asesor)
 LEFT JOIN LATERAL (SELECT w.id_trabajador,w.id_horario,w.id_tipo_vinculo_laboral FROM public.rrhh_trabajadores w WHERE w.id_persona=a.id_persona ORDER BY w.fecha_ingreso DESC,w.id_trabajador DESC LIMIT 1) tr ON true
 WHERE o.id_asesor IS NOT NULL OR ex.id_asesor IS NOT NULL OR EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=a.id_asesor)
 ) x),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_politica_version_v1(p_actor bigint,p_desde date,p_contado numeric,p_financiada numeric,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE nuevo bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 PERFORM sgi_asesores_privado.fecha_valida(p_desde,p_motivo);
 IF p_contado IS NULL OR p_financiada IS NULL OR p_contado NOT BETWEEN 0 AND 100 OR p_financiada NOT BETWEEN 0 AND 100 OR scale(p_contado)>4 OR scale(p_financiada)>4 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Tasas inválidas.'; END IF;
 PERFORM pg_advisory_xact_lock(283,1);
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas WHERE desde>=p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La versión debe ser posterior a las existentes.'; END IF;
 INSERT INTO sgi_asesores_privado.politicas(desde,tasa_contado,tasa_financiada,generado_por,motivo) VALUES(p_desde,p_contado,p_financiada,p_actor,trim(p_motivo)) RETURNING id_politica INTO nuevo;
 RETURN jsonb_build_object('id',nuevo,'motorHabilitado',false);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_laboral_version_v1(p_actor bigint,p_asesor bigint,p_desde date,p_sueldo numeric,p_moneda integer,p_horario bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a public.com_asesores%ROWTYPE; tr public.rrhh_trabajadores%ROWTYPE; nuevo bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 PERFORM sgi_asesores_privado.fecha_valida(p_desde,p_motivo);
 SELECT * INTO a FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.cfg_tipos_asesor WHERE id_tipo_asesor=a.id_tipo_asesor AND codigo='INTERNO') OR NOT EXISTS(SELECT 1 FROM public.sp_listar_asesores() o WHERE o.id_asesor=p_asesor) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor interno no operativo.'; END IF;
 SELECT w.* INTO tr FROM public.rrhh_trabajadores w JOIN public.cfg_estados_trabajador e USING(id_estado_trabajador) WHERE w.id_persona=a.id_persona AND e.codigo='ACTIVO' AND e.activo AND w.fecha_ingreso<=p_desde AND (w.fecha_cese IS NULL OR w.fecha_cese>=p_desde) ORDER BY w.fecha_ingreso DESC,w.id_trabajador DESC LIMIT 1;
 IF tr.id_trabajador IS NULL OR p_sueldo IS NULL OR p_sueldo<=0 OR p_sueldo>=1000000000000 OR scale(p_sueldo)>2 OR NOT EXISTS(SELECT 1 FROM public.cfg_monedas WHERE id_moneda=p_moneda AND activo) OR NOT EXISTS(SELECT 1 FROM public.rrhh_horarios WHERE id_horario=p_horario AND activo) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sueldo, vínculo, moneda u horario inválido.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=p_asesor AND desde>=p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La versión debe ser posterior a las existentes.'; END IF;
 INSERT INTO sgi_asesores_privado.condiciones_laborales(id_asesor,id_trabajador,desde,sueldo_mensual,id_moneda,id_horario,id_tipo_vinculo,generado_por,motivo)
 VALUES(p_asesor,tr.id_trabajador,p_desde,p_sueldo,p_moneda,p_horario,tr.id_tipo_vinculo_laboral,p_actor,trim(p_motivo)) RETURNING id_condicion INTO nuevo;
 RETURN jsonb_build_object('id',nuevo);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_externo_alta_v1(p_actor bigint,p_persona bigint,p_nombre text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE persona public.core_personas%ROWTYPE; nuevo bigint; tipo integer; estado integer;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 SELECT * INTO persona FROM public.core_personas WHERE id_persona=p_persona AND activo FOR UPDATE;
 IF NOT FOUND OR p_nombre IS NULL OR lower(trim(p_nombre))<>lower(concat_ws(' ',persona.nombres,persona.apellido_paterno,persona.apellido_materno)) OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 5 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Confirme la identidad y motivo.'; END IF;
 IF EXISTS(SELECT 1 FROM public.seg_usuarios WHERE id_usuario=p_actor AND id_persona=p_persona) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|No puede registrar su propio perfil.'; END IF;
 IF EXISTS(SELECT 1 FROM public.com_asesores WHERE id_persona=p_persona) OR EXISTS(SELECT 1 FROM public.rrhh_trabajadores WHERE id_persona=p_persona) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Existe un asesor o expediente laboral; requiere regularización.'; END IF;
 SELECT id_tipo_asesor INTO STRICT tipo FROM public.cfg_tipos_asesor WHERE codigo='EXTERNO' AND activo;
 SELECT id_estado_asesor INTO STRICT estado FROM public.cfg_estados_asesor WHERE codigo='INACTIVO' AND activo;
 nuevo:=nextval('public.com_asesores_id_asesor_seq'::regclass);
 INSERT INTO public.com_asesores(id_asesor,id_persona,id_tipo_asesor,id_estado_asesor,codigo,fecha_inicio,id_usuario_registro)
 OVERRIDING SYSTEM VALUE VALUES(nuevo,p_persona,tipo,estado,'ASE-'||lpad(nuevo::text,greatest(3,length(nuevo::text)),'0'),(now() AT TIME ZONE 'America/Lima')::date,p_actor);
 INSERT INTO sgi_asesores_privado.altas_externas(id_asesor,registrado_por,motivo) VALUES(nuevo,p_actor,trim(p_motivo));
 RETURN jsonb_build_object('id',nuevo,'operativo',false);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_externo_version_v1(p_actor bigint,p_asesor bigint,p_desde date,p_contado numeric,p_financiada numeric,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE nuevo bigint;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',p_asesor);
 PERFORM sgi_asesores_privado.fecha_valida(p_desde,p_motivo);
 PERFORM 1 FROM public.com_asesores a JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) JOIN sgi_asesores_privado.altas_externas e USING(id_asesor) WHERE a.id_asesor=p_asesor AND t.codigo='EXTERNO' FOR UPDATE OF a;
 IF NOT FOUND OR p_contado IS NULL OR p_financiada IS NULL OR p_contado NOT BETWEEN 0 AND 100 OR p_financiada NOT BETWEEN 0 AND 100 OR scale(p_contado)>4 OR scale(p_financiada)>4 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor externo o tasas inválidas.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_externas WHERE id_asesor=p_asesor AND desde>=p_desde) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La versión debe ser posterior a las existentes.'; END IF;
 INSERT INTO sgi_asesores_privado.condiciones_externas(id_asesor,desde,tasa_contado,tasa_financiada,generado_por,motivo) VALUES(p_asesor,p_desde,p_contado,p_financiada,p_actor,trim(p_motivo)) RETURNING id_condicion INTO nuevo;
 RETURN jsonb_build_object('id',nuevo);
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_fundamentos_listar_v1(bigint),public.sp_asesores_politica_version_v1(bigint,date,numeric,numeric,text),public.sp_asesores_laboral_version_v1(bigint,bigint,date,numeric,integer,bigint,text),public.sp_asesores_externo_alta_v1(bigint,bigint,text,text),public.sp_asesores_externo_version_v1(bigint,bigint,date,numeric,numeric,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_fundamentos_listar_v1(bigint),public.sp_asesores_politica_version_v1(bigint,date,numeric,numeric,text),public.sp_asesores_laboral_version_v1(bigint,bigint,date,numeric,integer,bigint,text),public.sp_asesores_externo_alta_v1(bigint,bigint,text,text),public.sp_asesores_externo_version_v1(bigint,bigint,date,numeric,numeric,text) TO sigi_app_user,sgi_backend_user,service_role;
