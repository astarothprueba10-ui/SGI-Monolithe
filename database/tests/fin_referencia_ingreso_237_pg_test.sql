-- 237: validacion de registro y unicidad; no persiste cambios de prueba.
DO $$
DECLARE r record; otro bigint; n bigint; esperado bigint; rol text;
BEGIN
 IF sgi_finanzas_privado.fn_fin_normalizar_referencia_v1('  ABC-001  ') IS DISTINCT FROM 'abc-001'
 OR sgi_finanzas_privado.fn_fin_normalizar_referencia_v1('   ') IS NOT NULL
 OR sgi_finanzas_privado.fn_fin_normalizar_referencia_v1('001') IS NOT DISTINCT FROM '1'
 THEN RAISE EXCEPTION 'Normalizacion incorrecta'; END IF;
 SELECT count(*) INTO esperado FROM public.fin_movimientos fm JOIN public.pag_pagos p USING(id_pago)
 JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 JOIN public.fin_categorias c USING(id_categoria) JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero)
 WHERE mp.codigo IN ('TRANSFERENCIA','DEPOSITO','YAPE_PLIN') AND t.codigo='INGRESO' AND e.codigo='CONFIRMADO';
 SELECT count(*) INTO n FROM sgi_finanzas_privado.fin_referencias_ingreso_v1;
 IF n<>esperado THEN RAISE EXCEPTION 'Registro incompleto'; END IF;
 SELECT id_movimiento,id_cuenta,fecha_bancaria,referencia_normalizada INTO r
 FROM sgi_finanzas_privado.fin_referencias_ingreso_v1 LIMIT 1;
 SELECT m.id_movimiento INTO otro FROM public.fin_movimientos m WHERE NOT EXISTS(
 SELECT 1 FROM sgi_finanzas_privado.fin_referencias_ingreso_v1 x WHERE x.id_movimiento=m.id_movimiento) LIMIT 1;
 IF r.id_movimiento IS NULL OR otro IS NULL THEN RAISE EXCEPTION 'Sin fixture de movimiento'; END IF;
 BEGIN
  INSERT INTO sgi_finanzas_privado.fin_referencias_ingreso_v1 VALUES(otro,r.id_cuenta,r.fecha_bancaria,r.referencia_normalizada);
  RAISE EXCEPTION 'Referencia duplicada aceptada';
 EXCEPTION WHEN unique_violation THEN NULL; END;
 BEGIN
  UPDATE public.fin_movimientos SET numero_operacion=numero_operacion WHERE id_movimiento=r.id_movimiento;
  IF NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.fin_referencias_ingreso_v1 WHERE id_movimiento=r.id_movimiento AND referencia_normalizada=r.referencia_normalizada)
  THEN RAISE EXCEPTION 'Reintento perdio registro'; END IF;
  RAISE SQLSTATE 'ZX001' USING MESSAGE='rollback';
 EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL; END;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
 IF has_table_privilege(rol,'sgi_finanzas_privado.fin_referencias_ingreso_v1','SELECT,INSERT,UPDATE,DELETE')
 OR has_function_privilege(rol,'sgi_finanzas_privado.fn_fin_sincronizar_referencia_v1(public.fin_movimientos)','EXECUTE')
 THEN RAISE EXCEPTION 'Acceso directo indebido'; END IF;
 END LOOP;
END $$;
SELECT '237: unicidad bancaria, backfill, reintento y permisos aprobados' resultado;
