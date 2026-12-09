-- Aditiva: condiciones personalizadas y MFA por operación. No crea comisiones.
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT IF EXISTS seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR'));
ALTER TABLE sgi_asesores_privado.condiciones_laborales ADD COLUMN IF NOT EXISTS esquema text NOT NULL DEFAULT 'GENERAL';
ALTER TABLE sgi_asesores_privado.condiciones_laborales ADD COLUMN IF NOT EXISTS tasa_contado numeric(7,4);
ALTER TABLE sgi_asesores_privado.condiciones_laborales ADD COLUMN IF NOT EXISTS tasa_financiada numeric(7,4);
ALTER TABLE sgi_asesores_privado.condiciones_laborales ADD CONSTRAINT condiciones_esquema_v2 CHECK(
 (esquema IN ('GENERAL','SUELDO_FIJO') AND tasa_contado IS NULL AND tasa_financiada IS NULL)
 OR (esquema='PERSONALIZADA' AND tasa_contado IS NOT NULL AND tasa_financiada IS NOT NULL AND tasa_contado BETWEEN 0 AND 100 AND tasa_financiada BETWEEN 0 AND 100));
CREATE OR REPLACE FUNCTION sgi_asesores_privado.nombre_actor(p_actor bigint) RETURNS text
LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
SELECT nullif(trim(concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)),'') FROM public.seg_usuarios u JOIN public.core_personas p USING(id_persona) WHERE u.id_usuario=p_actor
$$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.nombre_actor(bigint) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.sp_asesores_fundamentos_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.conditions_view');
 RETURN jsonb_build_object('motorHabilitado',false,
 'politicas',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.desde DESC NULLS LAST) FROM (
 SELECT id_politica id,desde,tasa_contado "tasaContado",tasa_financiada "tasaFinanciada",motivo,creado_en "creadoEn",generado_por "actor",sgi_asesores_privado.nombre_actor(generado_por) "actorNombre",lead(desde) OVER(ORDER BY desde NULLS LAST)-1 hasta FROM sgi_asesores_privado.politicas) x),'[]'::jsonb),
 'horarios',coalesce((SELECT jsonb_agg(jsonb_build_object('id',h.id_horario,'nombre',h.nombre) ORDER BY h.nombre) FROM public.rrhh_horarios h WHERE h.activo),'[]'::jsonb),
 'monedas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',m.id_moneda,'nombre',trim(m.codigo)) ORDER BY m.codigo) FROM public.cfg_monedas m WHERE m.activo),'[]'::jsonb),
 'asesores',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.nombre) FROM (
 SELECT a.id_asesor id,a.codigo,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,t.codigo tipo,
 (o.id_asesor IS NOT NULL) operativo,(ex.id_asesor IS NOT NULL) "externoRegistrado",
 tr.id_trabajador "idTrabajador",tr.id_horario "horarioActual",tr.id_tipo_vinculo_laboral "vinculoActual",
 coalesce((SELECT jsonb_agg(to_jsonb(l) ORDER BY l.desde DESC) FROM (
 SELECT c.id_condicion id,c.desde,c.sueldo_mensual sueldo,c.id_moneda "idMoneda",c.id_horario "idHorario",c.id_tipo_vinculo "idVinculo",h.nombre horario,trim(m.codigo) moneda,c.motivo,c.generado_por actor,sgi_asesores_privado.nombre_actor(c.generado_por) "actorNombre",c.esquema,c.tasa_contado "tasaContado",c.tasa_financiada "tasaFinanciada",c.creado_en "creadoEn",
 lead(c.desde) OVER(ORDER BY c.desde)-1 hasta FROM sgi_asesores_privado.condiciones_laborales c JOIN public.rrhh_horarios h USING(id_horario) JOIN public.cfg_monedas m USING(id_moneda) WHERE c.id_asesor=a.id_asesor) l),'[]'::jsonb) laborales,
 coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.desde DESC) FROM (
 SELECT e.id_condicion id,e.desde,e.tasa_contado "tasaContado",e.tasa_financiada "tasaFinanciada",e.motivo,e.generado_por actor,sgi_asesores_privado.nombre_actor(e.generado_por) "actorNombre",e.creado_en "creadoEn",lead(e.desde) OVER(ORDER BY e.desde)-1 hasta
 FROM sgi_asesores_privado.condiciones_externas e WHERE e.id_asesor=a.id_asesor) c),'[]'::jsonb) comerciales
 FROM public.com_asesores a JOIN public.core_personas p USING(id_persona) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
 LEFT JOIN public.sp_listar_asesores() o USING(id_asesor)
 LEFT JOIN sgi_asesores_privado.altas_externas ex USING(id_asesor)
 LEFT JOIN LATERAL (SELECT w.id_trabajador,w.id_horario,w.id_tipo_vinculo_laboral FROM public.rrhh_trabajadores w WHERE w.id_persona=a.id_persona ORDER BY w.fecha_ingreso DESC,w.id_trabajador DESC LIMIT 1) tr ON true
 WHERE o.id_asesor IS NOT NULL OR ex.id_asesor IS NOT NULL OR EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=a.id_asesor)
 ) x),'[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.sp_asesores_laboral_version_v2(p_actor bigint,p_asesor bigint,p_desde date,p_sueldo numeric,p_moneda integer,p_horario bigint,p_esquema text,p_contado numeric,p_financiada numeric,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE anterior sgi_asesores_privado.condiciones_laborales%ROWTYPE; resultado jsonb;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 SELECT * INTO anterior FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=p_asesor ORDER BY desde DESC LIMIT 1;
 IF p_esquema IS NULL OR p_esquema NOT IN ('GENERAL','SUELDO_FIJO','PERSONALIZADA') OR (p_esquema='PERSONALIZADA' AND (p_contado IS NULL OR p_financiada IS NULL OR p_contado NOT BETWEEN 0 AND 100 OR p_financiada NOT BETWEEN 0 AND 100 OR scale(p_contado)>4 OR scale(p_financiada)>4)) OR (p_esquema<>'PERSONALIZADA' AND (p_contado IS NOT NULL OR p_financiada IS NOT NULL)) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Esquema o tasas inválidas.'; END IF;
 IF p_esquema IS DISTINCT FROM coalesce(anterior.esquema,'GENERAL') OR p_contado IS DISTINCT FROM anterior.tasa_contado OR p_financiada IS DISTINCT FROM anterior.tasa_financiada THEN
   PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',p_asesor);
 END IF;
 resultado:=public.sp_asesores_laboral_version_v1(p_actor,p_asesor,p_desde,p_sueldo,p_moneda,p_horario,p_motivo);
 UPDATE sgi_asesores_privado.condiciones_laborales SET esquema=p_esquema,tasa_contado=p_contado,tasa_financiada=p_financiada WHERE id_condicion=(resultado->>'id')::bigint;
 RETURN resultado;
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_laboral_version_v2(bigint,bigint,date,numeric,integer,bigint,text,numeric,numeric,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_laboral_version_v2(bigint,bigint,date,numeric,integer,bigint,text,numeric,numeric,text) TO sigi_app_user,sgi_backend_user,service_role;
-- El método antiguo queda accesible solo por el propietario (la nueva versión lo invoca).
REVOKE EXECUTE ON FUNCTION public.sp_asesores_laboral_version_v1(bigint,bigint,date,numeric,integer,bigint,text) FROM sigi_app_user,sgi_backend_user,service_role;
