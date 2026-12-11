CREATE FUNCTION public.sp_listar_asesores() RETURNS TABLE(id_asesor bigint,nombre_completo text) LANGUAGE sql STABLE AS $$ SELECT a.id_asesor,p.nombres FROM public.com_asesores a JOIN public.core_personas p USING(id_persona) $$;

-- El permiso sintético usa nombres sin esquema; fijar la ruta como en las funciones de producción.
ALTER FUNCTION public.fn_usuario_tiene_permiso_seguridad(bigint,text) SET search_path=pg_catalog,public,pg_temp;
