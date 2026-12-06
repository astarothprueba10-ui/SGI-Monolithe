-- 231: validaciones de archivo, identidad y permisos. No escribe datos.
DO $$
DECLARE r text; f text;
BEGIN
 IF sgi_finanzas_privado.fn_prepago_extension_v1('comprobante.PDF','application/pdf',5242880)<>'pdf'
 OR sgi_finanzas_privado.fn_prepago_extension_v1('imagen.jpeg','image/jpeg',1)<>'jpg'
 OR sgi_finanzas_privado.fn_prepago_extension_v1('imagen.webp','image/webp',1)<>'webp'
 THEN RAISE EXCEPTION 'Extension incorrecta'; END IF;
 BEGIN
  PERFORM sgi_finanzas_privado.fn_prepago_extension_v1('comprobante.pdf','image/png',100);
  RAISE EXCEPTION 'Extension incorrecta admitida';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DATOS_INVALIDOS|%' THEN RAISE; END IF; END;
 BEGIN
  PERFORM sgi_finanzas_privado.fn_prepago_extension_v1('../comprobante.pdf','application/pdf',100);
  RAISE EXCEPTION 'Ruta admitida';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DATOS_INVALIDOS|%' THEN RAISE; END IF; END;
 BEGIN
  PERFORM sgi_finanzas_privado.fn_prepago_extension_v1('comprobante.pdf','application/pdf',5242881);
  RAISE EXCEPTION 'Tamano excedido admitido';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DATOS_INVALIDOS|%' THEN RAISE; END IF; END;
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
  IF has_table_privilege(r,'sgi_finanzas_privado.pag_evidencias_prepago_v1','SELECT,INSERT,UPDATE,DELETE')
  THEN RAISE EXCEPTION 'Acceso directo indebido'; END IF;
  FOREACH f IN ARRAY ARRAY['sp_portal_prepago_preparar_evidencia_v1(bigint,uuid,uuid,integer,date,text,numeric,text,text,bigint)',
   'sp_portal_prepago_registrar_evidencia_v1(bigint,uuid)',
   'sp_fin_prepago_revisar_evidencia_v1(bigint,uuid,text,text,bigint,date,text,numeric)',
   'sp_fin_prepago_prevalidar_aplicacion_v1(bigint,uuid)'] LOOP
    IF has_function_privilege(r,'sgi_finanzas_privado.'||f,'EXECUTE') THEN RAISE EXCEPTION 'Ejecucion indebida'; END IF;
  END LOOP;
 END LOOP;
 BEGIN
   PERFORM sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(-1,gen_random_uuid(),gen_random_uuid(),
      1,current_date,'test',100,'test.pdf','application/pdf',100);
   RAISE EXCEPTION 'Identidad invalida admitida';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PORTAL_ACCESO_DENEGADO|%' THEN RAISE; END IF; END;
 BEGIN
   PERFORM sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(-1,gen_random_uuid(),'VERIFICADA',null,1,current_date,'test',100);
   RAISE EXCEPTION 'Revisor invalido admitido';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF; END;
 IF NOT EXISTS(SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='sgi_finanzas_privado' AND c.relname='pag_evidencias_prepago_v1' AND c.relrowsecurity)
 THEN RAISE EXCEPTION 'RLS ausente'; END IF;
END $$;
SELECT '231: formato, tamano, permisos, RLS y actores invalidos aprobados' resultado;
