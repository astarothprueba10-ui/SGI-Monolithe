DO $$
DECLARE r text; f text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
  FOREACH f IN ARRAY ARRAY['sp_portal_prepago_cotizar_v1(bigint,uuid,bigint,text,numeric)',
   'sp_portal_prepago_conformar_v1(bigint,uuid,numeric)'] LOOP
    IF has_function_privilege(r,'sgi_finanzas_privado.'||f,'EXECUTE')
     THEN RAISE EXCEPTION 'Permiso prematuro de cotizacion'; END IF;
  END LOOP;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_politicas_prepago_v1 WHERE estado='APROBADA') THEN
  BEGIN
   PERFORM sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
   RAISE EXCEPTION 'Politica habilitada indebidamente';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_POLITICA_NO_APROBADA|%' THEN RAISE; END IF; END;
 END IF;
 BEGIN
  PERFORM sgi_finanzas_privado.sp_portal_prepago_conformar_v1(-1,gen_random_uuid(),100);
  RAISE EXCEPTION 'Identidad invalida aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PORTAL_ACCESO_DENEGADO|%' THEN RAISE; END IF; END;
END $$;
SELECT '230: bloqueo de politica, permisos e identidad aprobados' resultado;
