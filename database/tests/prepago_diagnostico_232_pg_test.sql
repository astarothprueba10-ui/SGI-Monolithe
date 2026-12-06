-- 232: diagnostico autorizado y permisos. Solo lectura.
DO $$
DECLARE fin bigint; r jsonb; rol text; esperado bigint;
BEGIN
 SELECT u.id_usuario INTO fin FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar) LIMIT 1;
 IF fin IS NULL THEN RAISE EXCEPTION 'No hay actor financiero de prueba'; END IF;
 r:=sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(fin);
 SELECT count(*) INTO esperado FROM public.pag_planes_pago p JOIN public.cfg_estados_plan_pago e USING(id_estado_plan_pago)
 WHERE p.es_vigente AND e.codigo='ACTIVO';
 IF (r->>'total')::bigint IS DISTINCT FROM esperado OR r->>'diagnostico' IS DISTINCT FROM 'true'
 THEN RAISE EXCEPTION 'Diagnostico inconsistente'; END IF;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
 IF has_function_privilege(rol,'sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(bigint)','EXECUTE')
 THEN RAISE EXCEPTION 'Ejecucion publica'; END IF;
 END LOOP;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_fin_prepago_diagnostico_v1(-1);
 RAISE EXCEPTION 'Actor invalido admitido';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF; END;
END $$;
SELECT '232: diagnostico, conteo y permisos aprobados' resultado;
