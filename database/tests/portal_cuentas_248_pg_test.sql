DO $$
DECLARE n int;
BEGIN
 IF has_function_privilege('anon','sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1()','EXECUTE')
 OR has_function_privilege('authenticated','sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1()','EXECUTE')
 THEN RAISE EXCEPTION 'Catálogo expuesto'; END IF;
 SELECT count(*) INTO n FROM jsonb_array_elements(sgi_finanzas_privado.fn_portal_catalogo_cuentas_v1()) j JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=(j->>'idCuenta')::bigint WHERE c.codigo ILIKE 'FIXTURE-%' OR c.codigo ILIKE 'DEMO-%' OR NOT c.activo OR NOT c.permite_ingresos;
 IF n<>0 THEN RAISE EXCEPTION 'Cuenta de prueba o inactiva expuesta'; END IF;
 IF position('id_cuenta_declarada' IN pg_get_functiondef('public.sp_portal_cliente_registrar_voucher_v1(bigint,uuid,character varying)'::regprocedure))=0 THEN RAISE EXCEPTION 'Falta declaración de cuenta'; END IF;
END $$;