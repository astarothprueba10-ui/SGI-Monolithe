-- 236: guardia de anulaciones. No crea ni modifica expedientes.
DO $$
DECLARE p record; r jsonb; rol text;
BEGIN
 FOR p IN SELECT DISTINCT id_venta FROM public.pag_planes_pago WHERE es_vigente LOOP
  r:=sgi_finanzas_privado.fn_prepago_dependencias_anulacion_v1(p.id_venta);
  IF (r->>'ejecuciones')::bigint=0 AND (r->>'evidenciasSinResolver')::bigint=0 AND (r->>'versiones')::bigint=0
  THEN PERFORM sgi_finanzas_privado.fn_prepago_guard_anulacion_v1(p.id_venta); END IF;
 END LOOP;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
  IF has_function_privilege(rol,'sgi_finanzas_privado.fn_prepago_guard_anulacion_v1(bigint)','EXECUTE') THEN
    RAISE EXCEPTION 'Acceso directo indebido'; END IF;
 END LOOP;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RAISE EXCEPTION 'Gate abierto'; END IF;
END $$;
SELECT '236: guardia de anulaciones, ventas existentes y permisos aprobados' resultado;
