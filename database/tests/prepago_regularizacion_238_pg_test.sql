DO $$
DECLARE r jsonb; p record; actor bigint; n integer:=0; rol text;
BEGIN
 r:=sgi_finanzas_privado.fn_prepago_desglosar_parcial_v1(180,20,10,'INTERES_PRIMERO_PROPUESTA_V1');
 IF (r->>'capitalPagado')::numeric<>0 OR (r->>'interesPendiente')::numeric<>10 OR (r->>'saldo')::numeric<>190 THEN RAISE EXCEPTION 'Parcial de interes'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_desglosar_parcial_v1(180,20,70,'INTERES_PRIMERO_PROPUESTA_V1');
 IF (r->>'capitalPagado')::numeric<>50 OR (r->>'capitalPendiente')::numeric<>130 OR (r->>'interesPendiente')::numeric<>0 OR (r->>'vinculante')::boolean THEN RAISE EXCEPTION 'Parcial capital'; END IF;
 r:=sgi_finanzas_privado.fn_prepago_desglosar_parcial_v1(180,20,200,'INTERES_PRIMERO_PROPUESTA_V1');
 IF (r->>'saldo')::numeric<>0 THEN RAISE EXCEPTION 'Pago total'; END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_desglosar_parcial_v1(180,20,201,'INTERES_PRIMERO_PROPUESTA_V1');
 RAISE EXCEPTION 'Sobrepago admitido';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DATOS_INVALIDOS|%' THEN RAISE; END IF; END;
 SELECT u.id_usuario INTO actor FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar) LIMIT 1;
 IF actor IS NULL THEN RAISE EXCEPTION 'Sin actor'; END IF;
 FOR p IN SELECT id_venta,id_plan_pago FROM public.pag_planes_pago WHERE es_vigente LOOP
 r:=sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(actor,p.id_venta);
 IF (r->>'idPlan')::bigint IS DISTINCT FROM p.id_plan_pago OR (r->>'permiteRegularizarAutomaticamente')::boolean
 OR (r->>'cantidadCuotasRegistradas')::int<>jsonb_array_length(r->'cuotas') THEN RAISE EXCEPTION 'Diagnostico inconsistente'; END IF;
 n:=n+1;
 END LOOP;
 IF n=0 THEN RAISE EXCEPTION 'Sin planes'; END IF;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
 IF has_function_privilege(rol,'sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(bigint,bigint)','EXECUTE') THEN RAISE EXCEPTION 'Permiso indebido'; END IF;
 END LOOP;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_fin_prepago_regularizacion_v1(-1,-1);
 RAISE EXCEPTION 'Actor invalido admitido';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF; END;
END $$;
SELECT '238: desglose hipotetico, sobrepago, diagnostico de planes y permisos aprobados' resultado;
