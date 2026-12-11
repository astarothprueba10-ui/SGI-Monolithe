-- Adaptadores de solo lectura de funciones CRM preexistentes, ausentes en el esquema mínimo.
CREATE FUNCTION public.sp_listar_asesores() RETURNS TABLE(id_asesor bigint) LANGUAGE sql STABLE AS $$
 SELECT a.id_asesor FROM public.com_asesores a JOIN public.cfg_estados_asesor e USING(id_estado_asesor) WHERE e.permite_operar AND a.fecha_fin IS NULL
$$;
CREATE FUNCTION public.sp_asesores_fundamentos_listar_v1(p_actor bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('asesores',coalesce(jsonb_agg(jsonb_build_object('id',a.id_asesor,'idTrabajador',w.id_trabajador,'nombre',p.nombres,'operativo',true,'laborales','[]'::jsonb,'comerciales','[]'::jsonb)),'[]'::jsonb)) FROM public.com_asesores a JOIN public.core_personas p USING(id_persona) LEFT JOIN public.rrhh_trabajadores w USING(id_persona)
$$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.elegibilidad(p bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('elegible',true,'fechaFirma',coalesce((SELECT fecha_firma FROM public.ven_contratos WHERE id_venta=p LIMIT 1),rrhh_contratos_privado.hoy()),'modalidad','CONTADO','precio',10000)
$$;
