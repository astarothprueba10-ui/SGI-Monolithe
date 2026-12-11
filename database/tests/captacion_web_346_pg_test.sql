\set ON_ERROR_STOP on
\ir ../migrations/346_captacion_web_cuota_global.sql
DO $$
DECLARE i int;
BEGIN
 FOR i IN 1..30 LOOP
  PERFORM sgi_captacion_privada.registrar_v1(gen_random_uuid(),'Prueba Global','9'||lpad((80000000+i)::text,8,'0'),NULL,true,NULL,NULL,NULL,NULL,NULL);
 END LOOP;
 BEGIN
  PERFORM sgi_captacion_privada.registrar_v1(gen_random_uuid(),'Prueba Limite','998000099',NULL,true,NULL,NULL,NULL,NULL,NULL);
  RAISE EXCEPTION 'FAIL: cuota global superada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'LEAD_LIMITE|%' THEN RAISE; END IF; END;
 IF (SELECT n_minuto FROM sgi_captacion_privada.cuota_global_web WHERE unico)<>30 THEN RAISE EXCEPTION 'FAIL: contador no acotado'; END IF;
 IF has_table_privilege('anon','sgi_captacion_privada.cuota_global_web','SELECT') THEN RAISE EXCEPTION 'FAIL: cuota pública'; END IF;
 RAISE NOTICE 'Captación 346: límite global con teléfonos distintos y permisos';
END $$;
