DO $$
DECLARE a bigint; p record; f bigint; sol uuid:=gen_random_uuid(); j jsonb; v jsonb; rol text;
BEGIN
 SELECT u.id_usuario INTO a FROM public.seg_usuarios u JOIN public.seg_usuarios_roles ur USING(id_usuario)
 JOIN public.seg_roles rr USING(id_rol) JOIN public.cfg_estados_usuario eu USING(id_estado_usuario)
 WHERE rr.codigo='CLIENTE' AND ur.activo AND rr.activo AND eu.activo AND eu.permite_acceso
 AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now()) AND EXISTS(
 SELECT 1 FROM jsonb_array_elements(public.sp_portal_cliente_resumen_v1(u.id_usuario)->'operaciones') o(value)
 WHERE o.value->'financiamiento'->>'idPlanPago' IS NOT NULL AND o.value->>'estado_venta' IN ('CONTRATADA','CONFIRMADA')) LIMIT 1;
 IF a IS NULL THEN RAISE EXCEPTION 'Sin cliente de prueba elegible para atencion'; END IF;
 SELECT (o.value->>'id_venta')::bigint venta,(o.value->'financiamiento'->>'idPlanPago')::bigint plan INTO p
 FROM jsonb_array_elements(public.sp_portal_cliente_resumen_v1(a)->'operaciones') o(value)
 WHERE o.value->'financiamiento'->>'idPlanPago' IS NOT NULL AND o.value->>'estado_venta' IN ('CONTRATADA','CONFIRMADA') LIMIT 1;
 SELECT u.id_usuario INTO f FROM public.seg_usuarios u JOIN public.cfg_estados_usuario eu USING(id_estado_usuario)
 WHERE eu.activo AND eu.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar)
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.edit'::varchar) LIMIT 1;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(a,sol,p.venta,'REDUCIR_PLAZO',100);
 j:=public.sp_portal_cliente_alertas_v1(a);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'items') x WHERE x->>'id'='ATENCION_PREPAGO:'||sol::text||':1' AND x->>'ruta'='/portal/cronograma?venta='||p.venta::text) THEN RAISE EXCEPTION 'Aviso recibido ausente'; END IF;
 PERFORM sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(f,sol,1,'EN_REVISION',NULL);
 PERFORM sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(f,sol,2,'REQUIERE_INFORMACION','Mensaje sintetico');
 j:=public.sp_portal_cliente_alertas_v1(a);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(j->'items') x WHERE x->>'id'='ATENCION_PREPAGO:'||sol::text||':3' AND x->>'detalle' LIKE '%Mensaje sintetico%') THEN RAISE EXCEPTION 'Aviso revision ausente'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(j->'items') x WHERE x->>'id'='ATENCION_PREPAGO:'||sol::text||':1') THEN RAISE EXCEPTION 'Aviso anterior repetido'; END IF;
 RAISE SQLSTATE 'ZX001' USING MESSAGE='rollback fixture';
 EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL; END;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 WHERE id_solicitud=sol) THEN RAISE EXCEPTION 'Fixture persistente'; END IF;
 v:=public.sp_portal_cliente_vouchers_v1(a);
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(v->'comprobantes') x WHERE NOT (x ? 'idPlan' AND x ? 'idCuota')) THEN RAISE EXCEPTION 'Identidad de cuota ausente'; END IF;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated'] LOOP
 IF has_function_privilege(rol,'public.sp_portal_cliente_alertas_v1(bigint)','EXECUTE') OR has_function_privilege(rol,'public.sp_portal_cliente_vouchers_v1(bigint)','EXECUTE') THEN RAISE EXCEPTION 'Acceso directo indebido'; END IF;
 END LOOP;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() OR sgi_finanzas_privado.fn_prepago_rectificacion_habilitada_v1() THEN RAISE EXCEPTION 'Gate abierto'; END IF;
END $$;
SELECT '244: aviso, revision, identidad de cuota, rollback y permisos aprobados' resultado;
