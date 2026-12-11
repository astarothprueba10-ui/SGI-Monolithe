-- Motor de comisiones preexistente: adaptador mínimo del esquema de pruebas.
CREATE TABLE sgi_asesores_privado.motor(unico boolean PRIMARY KEY,habilitado boolean NOT NULL);
INSERT INTO sgi_asesores_privado.motor VALUES(true,true);
-- El adaptador sp_listar_asesores existente en rrhh_liquidaciones_adapters se reutiliza.
CREATE FUNCTION public.sp_asesores_fundamentos_listar_v1(p_actor bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('asesores',coalesce(jsonb_agg(jsonb_build_object('id',a.id_asesor,'idTrabajador',w.id_trabajador,'nombre',p.nombres,'operativo',true,'laborales','[]'::jsonb,'comerciales','[]'::jsonb)),'[]'::jsonb)) FROM public.com_asesores a JOIN public.core_personas p USING(id_persona) LEFT JOIN public.rrhh_trabajadores w USING(id_persona)
$$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.elegibilidad(p bigint) RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT jsonb_build_object('elegible',true,'fechaFirma',coalesce((SELECT fecha_firma FROM public.ven_contratos WHERE id_venta=p LIMIT 1),rrhh_contratos_privado.hoy()),'modalidad','CONTADO','precio',10000)
$$;
