CREATE OR REPLACE FUNCTION public.sp_asesores_fundamentos_listar_v2(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 RETURN public.sp_asesores_fundamentos_listar_v1(p_actor)||jsonb_build_object('motorHabilitado',coalesce((SELECT habilitado FROM sgi_asesores_privado.motor WHERE unico),false));
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_fundamentos_listar_v2(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_fundamentos_listar_v2(bigint) TO sigi_app_user,sgi_backend_user,service_role;
