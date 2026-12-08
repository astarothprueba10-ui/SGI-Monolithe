-- 233: lectura y validacion de invariantes, sin modificar obligaciones.
DO $$
DECLARE b jsonb; f date[]:=ARRAY['2027-02-01','2027-03-01','2027-04-01','2027-05-01']::date[];
 r text; fin bigint;
BEGIN
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RAISE EXCEPTION 'Gate abierto'; END IF;
 IF EXISTS(SELECT 1 FROM public.cfg_tipos_aplicacion_pago WHERE codigo IN ('AMORTIZACION_CAPITAL','INTERES_DEVENGADO') AND activo)
 OR EXISTS(SELECT 1 FROM public.cfg_estados_plan_pago WHERE codigo='SUSTITUIDO' AND activo)
 OR EXISTS(SELECT 1 FROM public.cfg_estados_cuota WHERE codigo='SUSTITUIDA' AND activo)
 OR EXISTS(SELECT 1 FROM public.fin_categorias WHERE codigo='INGRESO_PREPAGO_VENTA' AND activo)
 THEN RAISE EXCEPTION 'Catalogo prematuramente activo'; END IF;
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(1000,500,0,250,'2027-01-01','2027-01-16',f,0,'REDUCIR_PLAZO');
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 BEGIN
  PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(jsonb_set(b,'{cuotas,0,capital}','999'::jsonb));
  RAISE EXCEPTION 'Cuota alterada aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_RESULTADO_INVALIDO|%' THEN RAISE; END IF; END;
 b:=sgi_finanzas_privado.fn_prepago_proyeccion_fecha_v1(1000,1000,0,250,'2027-01-01','2027-01-16',f,0,'LIQUIDACION_TOTAL');
 PERFORM sgi_finanzas_privado.fn_prepago_validar_resultado_v1(b);
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
  IF has_function_privilege(r,'sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(bigint,uuid)','EXECUTE')
   OR has_table_privilege(r,'sgi_finanzas_privado.pag_ejecuciones_prepago_v1','SELECT,INSERT,UPDATE,DELETE')
   THEN RAISE EXCEPTION 'Acceso prematuro'; END IF;
 END LOOP;
 SELECT u.id_usuario INTO fin FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar)
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.edit'::varchar) LIMIT 1;
 IF fin IS NULL THEN RAISE EXCEPTION 'Sin revisor de prueba'; END IF;
 BEGIN
  PERFORM sgi_finanzas_privado.sp_fin_prepago_aplicar_v1(fin,gen_random_uuid());
  RAISE EXCEPTION 'Aplicacion prematura aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_EJECUCION_BLOQUEADA|%' THEN RAISE; END IF; END;
END $$;
SELECT '233: cronograma, liquidacion, alteraciones, catalogos y gate aprobados' resultado;
