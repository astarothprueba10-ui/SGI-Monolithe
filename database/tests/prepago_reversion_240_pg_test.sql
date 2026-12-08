DO $$
DECLARE p record; actor bigint; politica record; solicitud uuid:=gen_random_uuid(); s record; r text; n bigint;
BEGIN
 SELECT u.id_usuario INTO actor FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar) LIMIT 1;
 SELECT pp.id_venta,pp.id_plan_pago,pp.id_moneda,pp.numero_cuotas INTO p FROM public.pag_planes_pago pp
 JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago) WHERE pp.es_vigente AND ep.codigo='ACTIVO'
 AND pp.numero_cuotas=(SELECT count(*) FROM public.pag_cuotas c WHERE c.id_plan_pago=pp.id_plan_pago) LIMIT 1;
 SELECT codigo,reglas INTO politica FROM sgi_finanzas_privado.pag_politicas_prepago_v1 WHERE estado='BORRADOR' LIMIT 1;
 IF actor IS NULL OR p.id_plan_pago IS NULL OR politica.codigo IS NULL THEN RAISE EXCEPTION 'Fixture no disponible'; END IF;
 PERFORM sgi_finanzas_privado.fn_prepago_guard_reversion_legada_v1(p.id_plan_pago);
 BEGIN
 INSERT INTO sgi_finanzas_privado.pag_solicitudes_prepago_v1
 (id_solicitud,id_venta,id_plan_origen,id_moneda,id_actor,codigo_politica,politica_snapshot,modalidad,estado,
 fecha_corte,monto_declarado,capital_antes,capital_extraordinario,interes_devengado,simulacion,conformidad_en)
 VALUES(solicitud,p.id_venta,p.id_plan_pago,p.id_moneda,actor,politica.codigo,politica.reglas,'REDUCIR_PLAZO','CONFORME',
 current_date,100,1000,100,0,jsonb_build_object('fixture',true),now());
 PERFORM sgi_finanzas_privado.fn_prepago_capturar_estado_v1(solicitud);
 SELECT id_plan_origen,cuotas,estado_financiero INTO s FROM sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1 WHERE id_solicitud=solicitud;
 IF s.id_plan_origen IS DISTINCT FROM p.id_plan_pago OR jsonb_array_length(s.cuotas)<>p.numero_cuotas
 OR s.estado_financiero IS DISTINCT FROM sgi_finanzas_privado.fn_prepago_estado_financiero_v1(p.id_venta,NULL)
 THEN RAISE EXCEPTION 'Captura inconsistente'; END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_capturar_estado_v1(solicitud);
 RAISE EXCEPTION 'Captura sobrescrita';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONFLICTO|%' THEN RAISE; END IF; END;
 RAISE SQLSTATE 'ZX001' USING MESSAGE='Revertir fixture';
 EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL; END;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1 WHERE id_solicitud=solicitud)
 OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=solicitud)
 THEN RAISE EXCEPTION 'Fixture persistio'; END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_fin_prepago_diagnostico_reversion_v1(actor,solicitud);
 RAISE EXCEPTION 'Ejecucion inexistente aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_NO_ENCONTRADO|%' THEN RAISE; END IF; END;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_fin_prepago_diagnostico_reversion_v1(-1,solicitud);
 RAISE EXCEPTION 'Actor invalido aceptado';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF; END;
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
 IF has_table_privilege(r,'sgi_finanzas_privado.pag_snapshots_reversion_prepago_v1','SELECT,INSERT,UPDATE,DELETE')
 OR has_function_privilege(r,'sgi_finanzas_privado.fn_prepago_capturar_estado_v1(uuid)','EXECUTE')
 OR has_function_privilege(r,'sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(bigint,uuid)','EXECUTE')
 THEN RAISE EXCEPTION 'Acceso indebido'; END IF;
 END LOOP;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RAISE EXCEPTION 'Gate abierto'; END IF;
END $$;
SELECT '240: captura previa, rechazo de sobrescritura, rollback, permisos y bloqueo aprobados' resultado;
