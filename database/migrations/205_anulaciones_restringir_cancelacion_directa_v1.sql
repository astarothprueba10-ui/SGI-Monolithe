-- El ejecutor autorizado SECURITY DEFINER conserva acceso como propietario.
REVOKE EXECUTE ON FUNCTION public.sp_crm_cancelar_venta_pendiente_v6(bigint,bigint,character varying) FROM PUBLIC, anon, authenticated, service_role, sigi_app_user, sgi_backend_user;
