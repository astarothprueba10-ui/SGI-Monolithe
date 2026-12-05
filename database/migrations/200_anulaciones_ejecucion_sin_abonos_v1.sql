-- 200: Ejecucion comercial controlada para expedientes sin dinero ni contrato vigente.
-- Las operaciones con dinero, cuotas, documentos o reservas agrupadas conservan el bloqueo.
BEGIN;
CREATE FUNCTION public.sp_crm_ejecutar_anulacion_sin_abonos_v1(p_actor bigint,p_solicitud bigint,p_version integer,p_motivo text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; lote bigint; estado_lote integer; estado_op text; disponible integer; resumen jsonb; resultado jsonb; estado_contrato text; contrato bigint; motivo text:=btrim(coalesce(p_motivo,''));
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0 OR p_version IS NULL OR p_version<=0 OR length(motivo) NOT BETWEEN 20 AND 2000 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Solicitud, version y sustento obligatorios.'; END IF;
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere permiso de Gerencia.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND THEN RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe el expediente.'; END IF;
 IF NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|Fuera de alcance.'; END IF;
 IF s.tipo_operacion='VENTA' THEN SELECT id_lote INTO lote FROM public.ven_ventas WHERE id_venta=s.id_venta; ELSE SELECT id_lote INTO lote FROM public.ven_reservas WHERE id_reserva=s.id_reserva; END IF;
 IF lote IS NULL THEN RAISE EXCEPTION 'OPERACION_NO_EXISTE|No existe la operación.'; END IF;
 SELECT id_estado_lote INTO estado_lote FROM public.inm_lotes WHERE id_lote=lote FOR UPDATE;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud FOR UPDATE;
 IF s.estado<>'APROBADA' OR s.version<>p_version THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Solo se ejecuta una aprobación vigente.'; END IF;
 IF p_actor=s.id_usuario_solicitante THEN RAISE EXCEPTION 'DENEGADO|El solicitante no puede ejecutar su propia anulación.'; END IF;
 IF s.requiere_revision_legal THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|La resolución contractual requiere una ejecución jurídica específica.'; END IF;
 IF s.tipo_operacion='VENTA' THEN
   PERFORM 1 FROM public.ven_ventas WHERE id_venta=s.id_venta FOR UPDATE;
   PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=s.id_venta FOR UPDATE;
   PERFORM 1 FROM public.ven_contratos WHERE id_venta=s.id_venta FOR UPDATE;
   PERFORM 1 FROM public.pag_planes_pago WHERE id_venta=s.id_venta FOR UPDATE;
   SELECT e.codigo INTO estado_op FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_venta=s.id_venta;
   SELECT c.id_contrato,e.codigo INTO contrato,estado_contrato FROM public.ven_contratos c JOIN public.cfg_estados_contrato e USING(id_estado_contrato) WHERE c.id_venta=s.id_venta ORDER BY c.id_contrato DESC LIMIT 1;
   IF estado_op<>'PENDIENTE' OR estado_contrato IS DISTINCT FROM 'PENDIENTE_FIRMA' OR EXISTS(SELECT 1 FROM public.ven_contratos c WHERE c.id_venta=s.id_venta AND c.fecha_firma IS NOT NULL) OR EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones a JOIN public.ven_contratos c USING(id_contrato) WHERE c.id_venta=s.id_venta AND a.firma_revisada) THEN RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La venta o contrato requieren resolución especializada.'; END IF;
 ELSE
   PERFORM 1 FROM public.ven_reservas WHERE id_reserva=s.id_reserva FOR UPDATE;
   SELECT e.codigo INTO estado_op FROM public.ven_reservas r JOIN public.cfg_estados_reserva e USING(id_estado_reserva) WHERE r.id_reserva=s.id_reserva;
   IF estado_op NOT IN ('PENDIENTE','VIGENTE') OR EXISTS(SELECT 1 FROM public.ven_reservas WHERE id_reserva=s.id_reserva AND fecha_vencimiento<=now()) OR EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 WHERE id_reserva=s.id_reserva) OR EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_lote=lote AND e.codigo<>'ANULADA') OR EXISTS(SELECT 1 FROM public.ven_reservas r JOIN public.cfg_estados_reserva e USING(id_estado_reserva) WHERE r.id_lote=lote AND r.id_reserva<>s.id_reserva AND e.codigo IN ('PENDIENTE','VIGENTE')) THEN RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separación requiere gestión integral o vencimiento automático.'; END IF;
 END IF;
 resumen:=public.fn_crm_resumen_financiero_anulacion_v1(s.tipo_operacion,coalesce(s.id_venta,s.id_reserva));
 IF (resumen->>'pagosHistoricos')::bigint>0 OR (resumen->>'vouchersHistoricos')::bigint>0 OR (resumen->>'comprobantesVenta')::bigint>0 OR (resumen->>'importeDeclarado')::numeric>0 OR (resumen->>'planesHistoricos')::bigint>0 OR (resumen->>'cuotasHistoricas')::bigint>0 THEN
   RAISE EXCEPTION 'REVISION_OBLIGATORIA|Hay dinero, comprobantes o financiación; no se puede liberar el lote sin liquidación.';
 END IF;
 IF s.requiere_revision_financiera AND NOT EXISTS(SELECT 1 FROM public.crm_anulaciones_revisiones r WHERE r.id_revision=(SELECT max(r2.id_revision) FROM public.crm_anulaciones_revisiones r2 WHERE r2.id_solicitud=s.id_solicitud AND r2.tipo_revision='FINANCIERA') AND r.resultado='CONFORME' AND r.detalle_revision->>'huella'=resumen->>'huella' AND r.id_usuario_revisor<>p_actor AND public.fn_usuario_tiene_permiso_seguridad(r.id_usuario_revisor,'annulments.review_finance'::varchar)) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|El dictamen financiero no está vigente.'; END IF;
 IF s.tipo_operacion='VENTA' THEN
  resultado:=public.sp_crm_cancelar_venta_pendiente_v6(p_actor,s.id_venta,motivo::varchar);
  IF NOT coalesce((resultado->>'success')::boolean,false) THEN RAISE EXCEPTION 'OPERACION_INVALIDA|No se pudo ejecutar la cancelación.'; END IF;
 ELSE
  SELECT id_estado_lote INTO STRICT disponible FROM public.cfg_estados_lote WHERE codigo='DISPONIBLE' AND activo;
  IF NOT EXISTS(SELECT 1 FROM public.cfg_estados_lote WHERE id_estado_lote=estado_lote AND codigo='RESERVADO') THEN RAISE EXCEPTION 'OPERACION_INVALIDA|El lote ya no está reservado.'; END IF;
  UPDATE public.ven_reservas SET id_estado_reserva=(SELECT id_estado_reserva FROM public.cfg_estados_reserva WHERE codigo='CANCELADA' AND activo),fecha_actualizacion=now() WHERE id_reserva=s.id_reserva;
  UPDATE public.inm_lotes SET id_estado_lote=disponible,fecha_actualizacion=now() WHERE id_lote=lote;
  INSERT INTO public.inm_lotes_historial_estado(id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario) VALUES(lote,estado_lote,disponible,left(motivo,255),now(),p_actor);
  resultado:=jsonb_build_object('estadoReserva','CANCELADA','estadoLote','DISPONIBLE');
 END IF;
 UPDATE public.crm_solicitudes_anulacion SET estado='EJECUTADA',id_usuario_ejecucion=p_actor,fecha_ejecucion=now(),fecha_actualizacion=now(),version=version+1 WHERE id_solicitud=s.id_solicitud;
 INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,evento,origen,id_usuario_actor,motivo,estado_anterior_operacion,estado_nuevo_operacion,estados_antes,estados_despues,impacto_financiero,detalles)
 VALUES(s.id_solicitud,s.tipo_operacion,s.id_reserva,s.id_venta,contrato,'ANULACION_EJECUTADA','USUARIO',p_actor,motivo,estado_op,CASE WHEN s.tipo_operacion='VENTA' THEN 'ANULADA' ELSE 'CANCELADA' END,jsonb_build_object('solicitud','APROBADA','operacion',estado_op),resultado||jsonb_build_object('solicitud','EJECUTADA'),resumen-'huella',jsonb_build_object('sinAbonos',true));
 RETURN jsonb_build_object('success',true,'idSolicitud',s.id_solicitud,'estadoSolicitud','EJECUTADA','version',s.version+1,'mensaje','Anulación comercial ejecutada sin afectar movimientos financieros.');
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_ejecutar_anulacion_sin_abonos_v1(bigint,bigint,integer,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_ejecutar_anulacion_sin_abonos_v1(bigint,bigint,integer,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
