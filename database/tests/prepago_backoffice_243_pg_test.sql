DO $$
DECLARE a bigint; p record; j jsonb; n integer:=0; aceptadas integer:=0; bloqueadas integer:=0; rol text;
BEGIN
 SELECT u.id_usuario INTO a FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE e.activo AND e.permite_acceso AND NOT u.requiere_cambio_password AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
 AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar) LIMIT 1;
 IF a IS NULL THEN RAISE EXCEPTION 'Sin actor financiero'; END IF;
 FOR p IN SELECT id_venta FROM public.pag_planes_pago WHERE es_vigente LOOP
  PERFORM sgi_finanzas_privado.fn_backoffice_prepago_permiso_v1(a,p.id_venta);
  BEGIN
   j:=sgi_finanzas_privado.sp_backoffice_prepago_proyectar_v1(a,p.id_venta,'LIQUIDACION_TOTAL',NULL);
   IF j->>'vinculante' IS DISTINCT FROM 'false' OR (j->>'capitalDespues')::numeric<>0 OR jsonb_array_length(j->'cuotasOriginales')=0 THEN RAISE EXCEPTION 'Proyeccion invalida'; END IF;
   aceptadas:=aceptadas+1;
  EXCEPTION WHEN raise_exception THEN
   IF SQLERRM NOT LIKE 'PREPAGO_CONCILIACION|%' AND SQLERRM NOT LIKE 'PREPAGO_NO_ELEGIBLE|%' THEN RAISE; END IF;
   bloqueadas:=bloqueadas+1;
  END;
  n:=n+1;
 END LOOP;
 IF n=0 THEN RAISE EXCEPTION 'Sin planes'; END IF;
 j:=sgi_finanzas_privado.sp_fin_prepago_historial_atenciones_v1(a,1,20,'');
 IF jsonb_typeof(j->'items') IS DISTINCT FROM 'array' OR (j->>'total')::bigint<jsonb_array_length(j->'items') THEN RAISE EXCEPTION 'Historial invalido'; END IF;
 BEGIN
 PERFORM sgi_finanzas_privado.sp_backoffice_prepago_proyectar_v1(-1,-1,'LIQUIDACION_TOTAL',NULL);
 RAISE EXCEPTION 'Actor invalido admitido';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF; END;
 FOREACH rol IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
 IF has_function_privilege(rol,'sgi_finanzas_privado.sp_backoffice_prepago_proyectar_v1(bigint,bigint,text,numeric)','EXECUTE')
 OR has_function_privilege(rol,'sgi_finanzas_privado.sp_fin_prepago_historial_atenciones_v1(bigint,integer,integer,text)','EXECUTE')
 THEN RAISE EXCEPTION 'Acceso directo indebido'; END IF;
 END LOOP;
 IF sgi_finanzas_privado.fn_prepago_ejecucion_habilitada_v1() THEN RAISE EXCEPTION 'Gate abierto'; END IF;
 RAISE NOTICE 'Planes: %, proyecciones: %, bloqueos esperados: %',n,aceptadas,bloqueadas;
END $$;
SELECT '243: acceso, elegibilidad, historial y bloqueo aprobados' resultado;
