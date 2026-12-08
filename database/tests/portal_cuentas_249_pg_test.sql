DO $$
DECLARE n int; n2 int;
BEGIN
 PERFORM set_config('sgi.portal_cuentas_ensayo','off',true);
 SELECT count(*) INTO n FROM jsonb_array_elements(sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1()) c WHERE (c->>'esEnsayo')::boolean;
 IF n<>0 THEN RAISE EXCEPTION 'Cuentas de ensayo visibles por defecto'; END IF;
 PERFORM set_config('sgi.portal_cuentas_ensayo','on',true);
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1()) j JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=(j->>'idCuenta')::bigint WHERE NOT c.activo OR NOT c.permite_ingresos OR c.codigo ILIKE 'DEMO-%') THEN RAISE EXCEPTION 'Cuenta no autorizada visible'; END IF;
 PERFORM set_config('sgi.portal_cuentas_ensayo','off',true);
 IF has_function_privilege('anon','sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1()','EXECUTE') THEN RAISE EXCEPTION 'Catálogo expuesto'; END IF;
END $$;