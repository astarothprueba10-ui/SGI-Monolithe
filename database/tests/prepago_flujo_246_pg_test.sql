-- Contrato de bloqueo y permisos. Ejecutar con administrador, no escribe registros.
DO $$
BEGIN
 IF sgi_finanzas_privado.fn_prepago_flujo_habilitado_v1() THEN RAISE EXCEPTION 'El flujo no debe quedar abierto'; END IF;
 BEGIN
  PERFORM sgi_finanzas_privado.sp_portal_prepago_flujo_cotizar_v1(-1,NULL,NULL,NULL,NULL,NULL,NULL,NULL);
  RAISE EXCEPTION 'Se permitió cotizar con gate cerrado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_EJECUCION_BLOQUEADA|%' THEN RAISE; END IF;
 END;
 IF has_function_privilege('anon','sgi_finanzas_privado.sp_portal_prepago_flujo_estado_v1(bigint,bigint)','EXECUTE')
 OR has_function_privilege('authenticated','sgi_finanzas_privado.sp_fin_prepago_flujo_revisar_v1(bigint,uuid,text,text,bigint,date,text,numeric)','EXECUTE')
 OR has_function_privilege('sgi_backend_user','sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(bigint,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'Permisos fuera del contrato'; END IF;
END $$;
