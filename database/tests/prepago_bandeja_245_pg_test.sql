-- Verificación no destructiva del contrato de lectura y permisos.
DO $$
BEGIN
 IF has_function_privilege('anon','sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(bigint)','EXECUTE')
 OR has_function_privilege('authenticated','sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(bigint)','EXECUTE')
 OR has_function_privilege('service_role','sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(bigint)','EXECUTE')
 THEN RAISE EXCEPTION 'Permiso de lectura expuesto'; END IF;
 IF NOT has_function_privilege('sgi_backend_user','sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(bigint)','EXECUTE')
 THEN RAISE EXCEPTION 'Falta permiso backend'; END IF;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() OR sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1()
 THEN RAISE EXCEPTION 'Operaciones monetarias habilitadas indebidamente'; END IF;
 BEGIN
  PERFORM sgi_finanzas_privado.sp_fin_prepago_operaciones_v1(-1);
  RAISE EXCEPTION 'Actor no autorizado admitido';
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF;
 END;
END $$;
