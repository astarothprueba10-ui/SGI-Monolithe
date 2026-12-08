-- 234: contraste con datos existentes, sin escritura.
DO $$
DECLARE p record; r jsonb; n numeric; actor bigint; rol text; total integer:=0;
BEGIN
 SELECT u.id_usuario INTO actor FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar) LIMIT 1;
 IF actor IS NULL THEN RAISE EXCEPTION 'Sin actor financiero'; END IF;
 FOR p IN SELECT pp.id_venta,pp.id_plan_pago,pp.capital_financiado,ep.codigo estado
 FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago) WHERE pp.es_vigente LOOP
  r:=sgi_finanzas_privado.sp_fin_prepago_resumen_versionado_v1(actor,p.id_venta);
  IF (r->>'idPlan')::bigint<>p.id_plan_pago OR (r->>'capitalContractual')::numeric<>p.capital_financiado
  THEN RAISE EXCEPTION 'Plan inconsistente'; END IF;
  SELECT coalesce(sum(public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)),0) INTO n
  FROM public.pag_cuotas c JOIN public.cfg_estados_cuota e USING(id_estado_cuota)
  WHERE c.id_plan_pago=p.id_plan_pago AND e.codigo NOT IN ('ANULADA','SUSTITUIDA') AND p.estado IN ('ACTIVO','COMPLETADO');
  IF (r->>'saldoExigible')::numeric IS DISTINCT FROM n THEN RAISE EXCEPTION 'Saldo inconsistente'; END IF;
  IF (r->>'cuotasParciales')::boolean AND r->>'capitalPendiente' IS NOT NULL
  THEN RAISE EXCEPTION 'Se invento desglose parcial'; END IF;
  total:=total+1;
 END LOOP;
 IF total=0 THEN RAISE EXCEPTION 'Sin planes'; END IF;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
 IF has_function_privilege(rol,'sgi_finanzas_privado.sp_fin_prepago_resumen_versionado_v1(bigint,bigint)','EXECUTE')
 THEN RAISE EXCEPTION 'Ejecucion indebida'; END IF;
 END LOOP;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_fin_prepago_resumen_versionado_v1(-1,-1);
 RAISE EXCEPTION 'Identidad indebida';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF; END;
END $$;
SELECT '234: saldos vigentes, capital contractual y permisos aprobados' resultado;
