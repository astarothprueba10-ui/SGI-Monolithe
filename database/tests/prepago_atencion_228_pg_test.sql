-- Execute as database owner in an environment with an eligible client and finance reviewer.
-- The inner subtransaction rolls back every test write.
DO $$
DECLARE
  cliente bigint; venta bigint; fin bigint; otra bigint;
  solicitud uuid:=gen_random_uuid(); r jsonb; antes bigint;
  v_rol text; v_funcion text; v_tabla text;
BEGIN
  FOREACH v_rol IN ARRAY ARRAY['anon','authenticated','service_role','sigi_app_user','sgi_backend_user'] LOOP
    FOREACH v_tabla IN ARRAY ARRAY['pag_atenciones_prepago_v1','pag_atenciones_prepago_eventos_v1'] LOOP
      IF has_table_privilege(v_rol,'sgi_finanzas_privado.'||v_tabla,'SELECT,INSERT,UPDATE,DELETE')
        THEN RAISE EXCEPTION 'Acceso directo indebido'; END IF;
    END LOOP;
  END LOOP;
  FOREACH v_rol IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
    FOREACH v_funcion IN ARRAY ARRAY[
      'sp_portal_prepago_solicitar_atencion_v1(bigint,uuid,bigint,text,numeric)',
      'sp_portal_prepago_listar_atenciones_v1(bigint)',
      'sp_fin_prepago_listar_atenciones_v1(bigint)',
      'sp_fin_prepago_revisar_atencion_v1(bigint,uuid,integer,text,text)'] LOOP
      IF has_function_privilege(v_rol,'sgi_finanzas_privado.'||v_funcion,'EXECUTE')
        THEN RAISE EXCEPTION 'Ejecucion publica indebida'; END IF;
    END LOOP;
  END LOOP;
  SELECT u.id_usuario,v.id_venta INTO cliente,venta
  FROM public.seg_usuarios u
  JOIN public.seg_usuarios_roles ur USING(id_usuario)
  JOIN public.seg_roles rr ON rr.id_rol=ur.id_rol AND rr.codigo='CLIENTE' AND rr.activo
  JOIN public.cfg_estados_usuario eu ON eu.id_estado_usuario=u.id_estado_usuario AND eu.activo AND eu.permite_acceso
  JOIN public.crm_clientes cl ON cl.id_persona=u.id_persona AND cl.activo
  JOIN public.ven_ventas_clientes vc ON vc.id_cliente=cl.id_cliente
  JOIN public.ven_ventas v ON v.id_venta=vc.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta AND ev.codigo IN ('CONTRATADA','CONFIRMADA')
  JOIN public.pag_planes_pago pp ON pp.id_venta=v.id_venta AND pp.es_vigente
  JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago AND ep.codigo='ACTIVO'
  WHERE ur.activo AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
    AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
      WHERE ct.id_venta=v.id_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE')
    AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 a WHERE a.id_actor=u.id_usuario AND a.id_venta=v.id_venta AND a.estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION'))
  LIMIT 1;
  SELECT u.id_usuario INTO fin FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
  WHERE e.activo AND e.permite_acceso AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now())
    AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.view'::varchar)
    AND public.fn_usuario_tiene_permiso_seguridad(u.id_usuario,'finance.edit'::varchar) LIMIT 1;
  IF cliente IS NULL OR fin IS NULL THEN RAISE EXCEPTION 'No hay datos aptos para prueba'; END IF;
  SELECT min(v.id_venta) INTO otra FROM public.ven_ventas v WHERE NOT EXISTS(
    SELECT 1 FROM jsonb_array_elements(public.sp_portal_cliente_resumen_v1(cliente)->'operaciones') x(value)
    WHERE (x.value->>'id_venta')::bigint=v.id_venta);
  SELECT count(*) INTO antes FROM sgi_finanzas_privado.pag_atenciones_prepago_v1;
  BEGIN
    r:=sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(cliente,solicitud,venta,'REDUCIR_PLAZO',1000);
    IF r->>'estado' IS DISTINCT FROM 'RECIBIDA' OR r->>'pagoRegistrado' IS DISTINCT FROM 'false'
      THEN RAISE EXCEPTION 'Registro incorrecto'; END IF;
    IF r IS DISTINCT FROM sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(cliente,solicitud,venta,'REDUCIR_PLAZO',1000)
      THEN RAISE EXCEPTION 'Fallo idempotencia'; END IF;
    BEGIN
      PERFORM sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(cliente,solicitud,venta,'REDUCIR_PLAZO',2000);
      RAISE EXCEPTION 'UUID duplicado aceptado';
    EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONFLICTO|%' THEN RAISE; END IF; END;
    IF otra IS NOT NULL THEN
      BEGIN
        PERFORM sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(cliente,gen_random_uuid(),otra,'REDUCIR_CUOTA',1000);
        RAISE EXCEPTION 'Venta ajena aceptada';
      EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PORTAL_VENTA_NO_AUTORIZADA|%' THEN RAISE; END IF; END;
    ELSE RAISE EXCEPTION 'No hay venta ajena para prueba'; END IF;
    BEGIN
      PERFORM sgi_finanzas_privado.sp_fin_prepago_listar_atenciones_v1(-1);
      RAISE EXCEPTION 'Actor financiero invalido aceptado';
    EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_DENEGADO|%' THEN RAISE; END IF; END;
    IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(sgi_finanzas_privado.sp_portal_prepago_listar_atenciones_v1(cliente)->'items') x WHERE x->>'idSolicitud'=solicitud::text)
       THEN RAISE EXCEPTION 'No aparece en portal'; END IF;
    IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(sgi_finanzas_privado.sp_fin_prepago_listar_atenciones_v1(fin)->'items') x WHERE x->>'idSolicitud'=solicitud::text)
       THEN RAISE EXCEPTION 'No aparece en finanzas'; END IF;
    r:=sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(fin,solicitud,1,'EN_REVISION',null);
    IF r->>'estado' IS DISTINCT FROM 'EN_REVISION' OR (r->>'versionRevision')::int<>2 THEN RAISE EXCEPTION 'Revision incorrecta'; END IF;
    IF r IS DISTINCT FROM sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(fin,solicitud,1,'EN_REVISION',null)
       THEN RAISE EXCEPTION 'Reintento revision incorrecto'; END IF;
    BEGIN
      PERFORM sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(fin,solicitud,1,'CANCELADA','Prueba');
      RAISE EXCEPTION 'Version vencida aceptada';
    EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'PREPAGO_CONFLICTO|%' THEN RAISE; END IF; END;
    r:=sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(fin,solicitud,2,'REQUIERE_INFORMACION','Verificar contrato');
    r:=sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(fin,solicitud,3,'EN_REVISION',null);
    r:=sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(fin,solicitud,4,'ATENDIDA','Respuesta administrativa');
    IF r->>'estado' IS DISTINCT FROM 'ATENDIDA' OR r->>'pagoRegistrado' IS DISTINCT FROM 'false'
      OR (SELECT count(*) FROM sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1 WHERE id_solicitud=solicitud)<>5
      THEN RAISE EXCEPTION 'Auditoria incorrecta'; END IF;
    RAISE SQLSTATE 'ZX001' USING MESSAGE='Revertir prueba';
  EXCEPTION WHEN SQLSTATE 'ZX001' THEN NULL; END;
  IF (SELECT count(*) FROM sgi_finanzas_privado.pag_atenciones_prepago_v1)<>antes
    OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1 WHERE id_solicitud=solicitud)
    THEN RAISE EXCEPTION 'La prueba dejo registros'; END IF;
END $$;
SELECT '228: permisos, registro, reintentos, titularidad, bandejas, revisiones, auditoria y rollback aprobados' resultado;
