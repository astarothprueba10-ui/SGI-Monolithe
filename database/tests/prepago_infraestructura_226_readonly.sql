-- Verificacion de migracion 226: solo lectura; ejecutar como propietario.
DO $$
DECLARE
    v_tabla text;
    v_rol text;
BEGIN
    FOREACH v_tabla IN ARRAY ARRAY['pag_politicas_prepago_v1','pag_solicitudes_prepago_v1',
        'pag_versiones_prepago_v1','pag_eventos_prepago_v1'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
            WHERE n.nspname='sgi_finanzas_privado' AND c.relname=v_tabla AND c.relrowsecurity) THEN
            RAISE EXCEPTION 'RLS ausente: %', v_tabla;
        END IF;
        FOREACH v_rol IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
            IF has_table_privilege(v_rol,'sgi_finanzas_privado.'||v_tabla,'SELECT,INSERT,UPDATE,DELETE') THEN
                RAISE EXCEPTION 'Permisos directos: % %',v_rol,v_tabla;
            END IF;
        END LOOP;
    END LOOP;
    IF EXISTS (SELECT 1 FROM sgi_finanzas_privado.pag_politicas_prepago_v1 WHERE estado='APROBADA')
        THEN RAISE EXCEPTION 'Politica habilitada sin integracion'; END IF;
    IF sgi_finanzas_privado.fn_prepago_devengo_prorrata_v1(25000,10,1200,'2027-01-01','2027-02-01','2027-01-01') <> 0
        OR sgi_finanzas_privado.fn_prepago_devengo_prorrata_v1(25000,10,1200,'2027-01-01','2027-02-01','2027-02-01') <> 208.33
        OR sgi_finanzas_privado.fn_prepago_devengo_prorrata_v1(25000,10,1200,'2027-01-01','2027-02-01','2027-01-16') <> 100.81
        OR sgi_finanzas_privado.fn_prepago_devengo_prorrata_v1(25000,0,1,'2027-01-01','2027-02-01','2027-01-16') <> 0
        THEN RAISE EXCEPTION 'Devengo incorrecto'; END IF;
    BEGIN
        PERFORM sgi_finanzas_privado.fn_prepago_devengo_prorrata_v1(25000,10,1200,'2027-01-01','2027-02-01','2027-02-02');
        RAISE EXCEPTION 'Se admitio un corte invalido';
    EXCEPTION WHEN raise_exception THEN
        IF SQLERRM NOT LIKE 'DEVENGO_INVALIDO|%' THEN RAISE; END IF;
    END;
END;
$$;
SELECT '226: controles de RLS, politica y devengo aprobados' AS resultado;
