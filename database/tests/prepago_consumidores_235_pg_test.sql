-- 235: clasificacion de obligaciones sustituidas y regresion de lectura.
DO $$
DECLARE j jsonb; p record; a bigint; r jsonb; c jsonb; n int:=0;
BEGIN
 j:=public.fn_crm_clasificar_cuota_v1('SUSTITUIDA',100,0,'2026-01-01','2026-12-06');
 IF j->>'estado' IS DISTINCT FROM 'SUSTITUIDA' OR (j->>'saldoCuota')::numeric<>0
 OR (j->>'abonadoConfirmado')::numeric<>0 OR (j->>'saldoBruto')::numeric<>100
 OR (j->>'cuotaAtrasada')::boolean OR (j->>'proxima7Dias')::boolean THEN RAISE EXCEPTION 'Sustituida incorrecta'; END IF;
 j:=public.fn_crm_clasificar_cuota_v1('SUSTITUIDA',100,25,'2026-12-07','2026-12-06');
 IF (j->>'abonadoConfirmado')::numeric<>25 OR (j->>'saldoCuota')::numeric<>0
 OR (j->>'saldoBruto')::numeric<>75 OR (j->>'proxima7Dias')::boolean THEN RAISE EXCEPTION 'Sustituida parcial incorrecta'; END IF;
 j:=public.fn_crm_clasificar_cuota_v1('PENDIENTE',100,0,'2026-01-01','2026-12-06');
 IF j->>'estado' IS DISTINCT FROM 'VENCIDA' OR (j->>'saldoCuota')::numeric<>100 THEN RAISE EXCEPTION 'Regresion vencida'; END IF;
 SELECT u.id_usuario INTO a FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar)
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'sales.view'::varchar)
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'financing.view'::varchar) ORDER BY u.id_usuario LIMIT 1;
 IF a IS NULL THEN RAISE EXCEPTION 'No hay actor de prueba'; END IF;
 FOR p IN SELECT pp.id_venta,pp.id_plan_pago FROM public.pag_planes_pago pp WHERE pp.es_vigente
 AND public.fn_crm_puede_consultar_venta_v1(a,pp.id_venta) LOOP
  r:=public.sp_crm_saldo_venta_v1(a,p.id_venta); c:=public.sp_crm_cronograma_venta_v4(a,p.id_venta);
  IF (r->>'idPlanPago')::bigint IS DISTINCT FROM p.id_plan_pago THEN RAISE EXCEPTION 'Plan incorrecto'; END IF;
  n:=n+1;
 END LOOP;
 IF n=0 THEN RAISE EXCEPTION 'Sin ventas para prueba'; END IF;
 PERFORM public.sp_fin_movimientos_backoffice_v1(a,'',1,20);
 IF EXISTS(SELECT 1 FROM public.fn_fin_alertas_cuotas_base_v1((now() AT TIME ZONE 'America/Lima')::date) al
 JOIN public.pag_cuotas q USING(id_cuota) JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE ec.codigo='SUSTITUIDA')
 THEN RAISE EXCEPTION 'Alerta de cuota sustituida'; END IF;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RAISE EXCEPTION 'Gate abierto'; END IF;
END $$;
SELECT '235: clasificacion, saldos, cronograma, movimientos y gate aprobados' resultado;
