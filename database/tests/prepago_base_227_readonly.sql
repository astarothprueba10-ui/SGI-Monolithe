-- Prueba de permisos y rechazo de identidad, sin escritura.
DO $$
DECLARE
    r text;
    f text := 'sgi_finanzas_privado.sp_portal_prepago_base_v1(bigint,bigint)';
BEGIN
    FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
        IF has_function_privilege(r,f,'EXECUTE') THEN
            RAISE EXCEPTION 'Permiso indebido: %',r;
        END IF;
    END LOOP;
    FOREACH r IN ARRAY ARRAY['sigi_app_user','sgi_backend_user'] LOOP
        IF NOT has_function_privilege(r,f,'EXECUTE') THEN
            RAISE EXCEPTION 'Permiso faltante: %',r;
        END IF;
    END LOOP;
    BEGIN
        PERFORM sgi_finanzas_privado.sp_portal_prepago_base_v1(-1,-1);
        RAISE EXCEPTION 'Se admitio identidad invalida';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE 'PORTAL_ACCESO_DENEGADO|%' THEN RAISE; END IF;
    END;
END;
$$;
SELECT '227: permisos y rechazo de identidad aprobados' resultado;
