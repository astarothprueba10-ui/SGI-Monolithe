-- 204: acceso limitado de revisores, catálogo de egresos y congelamiento de nuevos cobros.
BEGIN;
CREATE FUNCTION public.sp_crm_cuentas_egreso_anulacion_v1(p_actor bigint,p_solicitud bigint) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; moneda text;
BEGIN
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.reject'::varchar),false) OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|No tiene alcance para esta liquidación.'; END IF;
 SELECT l.moneda INTO moneda FROM public.crm_anulaciones_liquidaciones l WHERE l.id_solicitud=p_solicitud;
 RETURN jsonb_build_object('cuentas',coalesce((SELECT jsonb_agg(jsonb_build_object('idCuenta',c.id_cuenta_financiera,'nombre',c.nombre,'moneda',m.codigo,'terminaEn',right(coalesce(c.numero_cuenta,''),4)) ORDER BY c.nombre) FROM public.fin_cuentas_financieras c JOIN public.cfg_monedas m USING(id_moneda) WHERE c.activo AND c.permite_egresos AND c.fecha_cierre IS NULL AND m.codigo=moneda AND c.codigo NOT ILIKE 'DEMO-%'),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_cuentas_egreso_anulacion_v1(bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_cuentas_egreso_anulacion_v1(bigint,bigint) TO sigi_app_user,sgi_backend_user;
CREATE FUNCTION sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(p_venta bigint,p_reserva bigint) RETURNS boolean LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_venta=p_venta AND e.codigo='ANULADA')
 OR EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta LEFT JOIN public.crm_anulaciones_regularizacion z USING(id_solicitud)
 WHERE (s.id_venta=p_venta OR s.id_reserva=p_reserva OR v.id_reserva=p_reserva OR (s.id_reserva IS NOT NULL AND EXISTS(SELECT 1 FROM public.ven_ventas vv WHERE vv.id_venta=p_venta AND vv.id_reserva=s.id_reserva))) AND (s.estado='APROBADA' OR (s.categoria_motivo='PLAZO_VENCIDO' AND z.fecha_autorizacion IS NOT NULL)));
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(bigint,bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
CREATE FUNCTION sgi_finanzas_privado.trg_anulacion_cobro_v1() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE venta bigint; reserva bigint;
BEGIN
 IF TG_TABLE_NAME='pag_pagos' THEN
  IF TG_OP='UPDATE' THEN
   IF NEW.id_venta IS NOT DISTINCT FROM OLD.id_venta AND NEW.id_reserva IS NOT DISTINCT FROM OLD.id_reserva AND NEW.id_plan_pago IS NOT DISTINCT FROM OLD.id_plan_pago AND NEW.monto IS NOT DISTINCT FROM OLD.monto AND NEW.id_estado_pago IS NOT DISTINCT FROM OLD.id_estado_pago THEN RETURN NEW; END IF;
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.cfg_estados_pago WHERE id_estado_pago=NEW.id_estado_pago AND codigo IN ('REGISTRADO','CONFIRMADO')) THEN RETURN NEW; END IF;
  venta:=NEW.id_venta;reserva:=NEW.id_reserva;
  IF venta IS NULL AND NEW.id_plan_pago IS NOT NULL THEN SELECT id_venta INTO venta FROM public.pag_planes_pago WHERE id_plan_pago=NEW.id_plan_pago; END IF;
 ELSIF TG_TABLE_NAME='pag_cargas_voucher_cuota' THEN
  IF TG_OP='UPDATE' THEN RETURN NEW; END IF;
  venta:=NEW.id_venta;
 ELSIF TG_TABLE_NAME='pag_aplicaciones_pago' THEN
  IF NOT NEW.activo THEN RETURN NEW; END IF;
  IF TG_OP='UPDATE' THEN
   IF NEW.activo=OLD.activo AND NEW.id_pago=OLD.id_pago AND NEW.id_plan_pago IS NOT DISTINCT FROM OLD.id_plan_pago AND NEW.id_cuota IS NOT DISTINCT FROM OLD.id_cuota AND NEW.monto_aplicado=OLD.monto_aplicado THEN RETURN NEW; END IF;
  END IF;
  SELECT p.id_venta INTO venta FROM public.pag_planes_pago p WHERE p.id_plan_pago=NEW.id_plan_pago;
  IF venta IS NULL THEN SELECT p.id_venta,p.id_reserva INTO venta,reserva FROM public.pag_pagos p WHERE p.id_pago=NEW.id_pago; END IF;
 ELSIF TG_TABLE_NAME='pag_separaciones_grupo_distribucion_v1' THEN
  IF TG_OP='UPDATE' THEN
   IF NEW.id_venta IS NOT DISTINCT FROM OLD.id_venta AND NEW.id_reserva=OLD.id_reserva AND NEW.monto=OLD.monto THEN RETURN NEW; END IF;
  END IF;
  venta:=NEW.id_venta;reserva:=NEW.id_reserva;
 END IF;
 -- El bloqueo de la operación serializa la validación con la resolución definitiva.
 IF venta IS NOT NULL THEN PERFORM 1 FROM public.ven_ventas WHERE id_venta=venta FOR SHARE; END IF;
 IF reserva IS NOT NULL THEN PERFORM 1 FROM public.ven_reservas WHERE id_reserva=reserva FOR SHARE; END IF;
 IF sgi_finanzas_privado.fn_anulacion_cobro_bloqueado_v1(venta,reserva) THEN RAISE EXCEPTION 'OPERACION_EN_ANULACION|La operación está aprobada para regularización o anulada. No se admite un nuevo cobro/aplicación.'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.trg_anulacion_cobro_v1() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
CREATE TRIGGER trg_anulacion_pagos_v1 BEFORE INSERT OR UPDATE ON public.pag_pagos FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_anulacion_cobro_v1();
CREATE TRIGGER trg_anulacion_carga_cuota_v1 BEFORE INSERT ON public.pag_cargas_voucher_cuota FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_anulacion_cobro_v1();
CREATE TRIGGER trg_anulacion_aplicaciones_v1 BEFORE INSERT OR UPDATE ON public.pag_aplicaciones_pago FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_anulacion_cobro_v1();
CREATE TRIGGER trg_anulacion_distribucion_v1 BEFORE INSERT OR UPDATE ON public.pag_separaciones_grupo_distribucion_v1 FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_anulacion_cobro_v1();
CREATE OR REPLACE FUNCTION public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor bigint, p_tipo character varying, p_id_operacion bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
  SELECT
    p_actor IS NOT NULL AND p_actor>0
    AND p_id_operacion IS NOT NULL AND p_id_operacion>0
    AND COALESCE(public.fn_usuario_tiene_permiso_seguridad(
          p_actor,'annulments.view'::varchar),false)
    AND (
      -- Alcance global, coherente con el listado actual de operaciones.
      (
        EXISTS (
          SELECT 1 FROM public.seg_usuarios_roles ur
          JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
          WHERE ur.id_usuario=p_actor
            AND ur.activo AND ur.fecha_revocacion IS NULL
            AND rol.activo
            AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.scope_all'::varchar),false)
        )
        AND (
          (p_tipo='VENTA' AND EXISTS (
             SELECT 1 FROM public.ven_ventas v
             WHERE v.id_venta=p_id_operacion
          ))
          OR
          (p_tipo='SEPARACION' AND EXISTS (
             SELECT 1 FROM public.ven_reservas r
             WHERE r.id_reserva=p_id_operacion
          ))
        )
      )
      OR
      -- Legal: acceso únicamente a expedientes de su función, sin permisos globales de ventas.
      (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_legal'::varchar),false)
       AND NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false)
       AND NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.reject'::varchar),false)
       AND EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.tipo_operacion=p_tipo AND coalesce(s.id_venta,s.id_reserva)=p_id_operacion
          AND s.id_usuario_solicitante IS DISTINCT FROM p_actor AND
          (s.estado='PENDIENTE_LEGAL' OR s.estado='APROBADA' OR (s.estado='EJECUTADA' AND (s.categoria_motivo='PLAZO_VENCIDO' AND s.requiere_revision_financiera OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion z WHERE z.id_solicitud=s.id_solicitud))))))
      OR
      -- Venta de registro propio o cartera asociada.
      (p_tipo='VENTA' AND EXISTS (
         SELECT 1 FROM public.ven_ventas v
         WHERE v.id_venta=p_id_operacion
           AND (
             v.id_usuario_registro=p_actor
             OR EXISTS (
               SELECT 1 FROM public.com_ventas_asesores va
               JOIN public.com_asesores a ON a.id_asesor=va.id_asesor
               JOIN public.seg_usuarios u ON u.id_persona=a.id_persona
               WHERE va.id_venta=v.id_venta AND u.id_usuario=p_actor
             )
           )
      ))
      OR
      -- Separación de registro propio o de prospecto en cartera.
      (p_tipo='SEPARACION' AND EXISTS (
         SELECT 1 FROM public.ven_reservas r
         JOIN public.inm_lotes l ON l.id_lote=r.id_lote
         WHERE r.id_reserva=p_id_operacion
           AND (
             r.id_usuario_registro=p_actor
             OR EXISTS (
               SELECT 1 FROM public.crm_prospectos pro
               JOIN public.crm_prospectos_intereses i
                 ON i.id_prospecto=pro.id_prospecto
                AND i.id_proyecto=l.id_proyecto AND i.activo
               WHERE pro.id_persona=r.id_persona
                 AND public.fn_crm_puede_consultar_prospecto(p_actor,pro.id_prospecto)
             )
           )
      ))
    );
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_regularizar_anulacion_v1(p_actor bigint, p_solicitud bigint, p_version integer, p_accion character varying, p_sustento text, p_evidencia bigint DEFAULT NULL::bigint, p_cuenta bigint DEFAULT NULL::bigint, p_fecha date DEFAULT NULL::date, p_referencia character varying DEFAULT NULL::character varying, p_mecanismo character varying DEFAULT NULL::character varying, p_liberar boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 s public.crm_solicitudes_anulacion%ROWTYPE; z public.crm_anulaciones_regularizacion%ROWTYPE; li public.crm_anulaciones_liquidaciones%ROWTYPE;
 v_venta public.ven_ventas%ROWTYPE; v_reserva public.ven_reservas%ROWTYPE; v_contrato public.ven_contratos%ROWTYPE; v_lote public.inm_lotes%ROWTYPE;
 v_resumen jsonb; v_huella text; v_operacion text; v_motivo text:=btrim(coalesce(p_sustento,'')); v_ref text:=btrim(coalesce(p_referencia,'')); v_estado text; v_lote_estado text; v_destino integer; v_fecha date:=(now() AT TIME ZONE 'America/Lima')::date; v_egreso bigint; v_categoria bigint; v_confirmado integer; v_hash text; v_doc_actor bigint; v_evento text; v_es_caducidad boolean;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0 OR p_version IS NULL OR p_version<1 OR p_accion IS NULL OR p_accion NOT IN ('LEGAL','AUTORIZAR','LIQUIDAR','CERRAR','REABRIR') OR length(v_motivo) NOT BETWEEN 40 AND 2000 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Complete los datos y sustento del paso.'; END IF;
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso al módulo.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|Expediente fuera de alcance.'; END IF;
 IF p_actor=s.id_usuario_solicitante THEN RAISE EXCEPTION 'DENEGADO|El solicitante no puede regularizar su propio expediente.'; END IF;
 IF p_accion IN ('AUTORIZAR','CERRAR','REABRIR') THEN
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere Gerencia.'; END IF;
 ELSE
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,CASE WHEN p_accion='LEGAL' THEN 'annulments.review_legal'::varchar ELSE 'annulments.review_finance'::varchar END),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.reject'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere un revisor independiente.'; END IF;
 END IF;
 -- Serializa sobre el mismo lote y las obligaciones antes de releer la versión.
 IF s.tipo_operacion='VENTA' THEN
  SELECT * INTO v_venta FROM public.ven_ventas WHERE id_venta=s.id_venta;
  SELECT * INTO v_lote FROM public.inm_lotes WHERE id_lote=v_venta.id_lote FOR UPDATE;
  SELECT * INTO v_venta FROM public.ven_ventas WHERE id_venta=s.id_venta FOR UPDATE;
  PERFORM 1 FROM public.ven_contratos WHERE id_venta=s.id_venta ORDER BY id_contrato FOR UPDATE;
  SELECT * INTO v_contrato FROM public.ven_contratos WHERE id_venta=s.id_venta ORDER BY id_contrato DESC LIMIT 1;
  PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=s.id_venta FOR UPDATE;
  PERFORM 1 FROM public.pag_planes_pago WHERE id_venta=s.id_venta ORDER BY id_plan_pago FOR UPDATE;
  PERFORM 1 FROM public.pag_cuotas c JOIN public.pag_planes_pago p USING(id_plan_pago) WHERE p.id_venta=s.id_venta ORDER BY c.id_cuota FOR UPDATE OF c;
  IF v_venta.id_reserva IS NOT NULL THEN SELECT * INTO v_reserva FROM public.ven_reservas WHERE id_reserva=v_venta.id_reserva FOR UPDATE; END IF;
  SELECT codigo INTO v_estado FROM public.cfg_estados_venta WHERE id_estado_venta=v_venta.id_estado_venta;
 ELSE
  SELECT * INTO v_reserva FROM public.ven_reservas WHERE id_reserva=s.id_reserva;
  SELECT * INTO v_lote FROM public.inm_lotes WHERE id_lote=v_reserva.id_lote FOR UPDATE;
  SELECT * INTO v_reserva FROM public.ven_reservas WHERE id_reserva=s.id_reserva FOR UPDATE;
  SELECT codigo INTO v_estado FROM public.cfg_estados_reserva WHERE id_estado_reserva=v_reserva.id_estado_reserva;
 END IF;
 PERFORM 1 FROM public.pag_pagos p WHERE p.id_venta=s.id_venta OR p.id_reserva=v_reserva.id_reserva OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 g WHERE g.id_pago=p.id_pago AND g.id_reserva=v_reserva.id_reserva) ORDER BY p.id_pago FOR UPDATE;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud FOR UPDATE;
 IF s.version<>p_version THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Actualice el expediente.'; END IF;
 SELECT * INTO z FROM public.crm_anulaciones_regularizacion WHERE id_solicitud=p_solicitud FOR UPDATE;
 IF z.fecha_cierre IS NOT NULL THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La regularización ya fue cerrada.'; END IF;
 v_es_caducidad:=s.estado='EJECUTADA' AND s.categoria_motivo='PLAZO_VENCIDO' AND s.tipo_operacion='SEPARACION';
 IF s.estado<>'APROBADA' AND NOT v_es_caducidad THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|Se requiere expediente aprobado o caducidad automática.'; END IF;
 IF p_accion='REABRIR' THEN
  IF z.fecha_liquidacion IS NOT NULL THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|Existe liquidación verificada; requiere una corrección financiera separada.'; END IF;
  IF z.id_solicitud IS NOT NULL THEN
   INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_venta,id_reserva,evento,origen,id_usuario_actor,motivo,detalles)
   VALUES(s.id_solicitud,s.tipo_operacion,s.id_venta,s.id_reserva,'REGULARIZACION_REABIERTA','USUARIO',p_actor,v_motivo,jsonb_build_object('anterior',to_jsonb(z)));
   DELETE FROM public.crm_anulaciones_regularizacion WHERE id_solicitud=p_solicitud;
  END IF;
  UPDATE public.crm_solicitudes_anulacion SET estado=CASE WHEN v_es_caducidad THEN estado ELSE 'PENDIENTE_FINANZAS' END,requiere_revision_financiera=true,version=version+1,fecha_actualizacion=now() WHERE id_solicitud=p_solicitud;
  RETURN jsonb_build_object('success',true,'idSolicitud',p_solicitud,'version',s.version+1,'mensaje','Regularización reabierta para revisión; no se modificaron pagos.');
 END IF;
 IF s.tipo_operacion='VENTA' AND (v_estado NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA') OR v_contrato.id_contrato IS NULL OR (SELECT count(*) FROM public.ven_contratos WHERE id_venta=s.id_venta)<>1) THEN RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|Estado de venta o contrato requiere revisión especializada.'; END IF;
 IF s.tipo_operacion='SEPARACION' AND (EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_reserva=s.id_reserva AND e.codigo<>'ANULADA') OR (v_es_caducidad AND v_estado<>'VENCIDA') OR (NOT v_es_caducidad AND v_estado NOT IN ('PENDIENTE','VIGENTE'))) THEN RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separación está asociada a otra operación o cambió de estado.'; END IF;
 IF s.tipo_operacion='VENTA' AND v_reserva.id_reserva IS NOT NULL AND EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion a JOIN public.crm_anulaciones_regularizacion x USING(id_solicitud) WHERE a.id_reserva=v_reserva.id_reserva AND x.fecha_liquidacion IS NOT NULL) THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|La separación asociada ya tuvo liquidación; evite duplicar importes.'; END IF;
 IF s.tipo_operacion='SEPARACION' AND EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.crm_solicitudes_anulacion a ON a.id_venta=v.id_venta JOIN public.crm_anulaciones_regularizacion x USING(id_solicitud) WHERE v.id_reserva=s.id_reserva AND x.fecha_liquidacion IS NOT NULL) THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Una venta asociada ya tuvo liquidación.'; END IF;
 v_resumen:=public.fn_crm_resumen_financiero_anulacion_v1(s.tipo_operacion,coalesce(s.id_venta,s.id_reserva));
 v_huella:=sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,v_resumen);
 v_operacion:=sgi_finanzas_privado.fn_anulacion_huella_operacion_v1(p_solicitud);
 SELECT * INTO li FROM public.crm_anulaciones_liquidaciones WHERE id_solicitud=p_solicitud FOR UPDATE;
 IF v_huella IS NULL OR li.id_solicitud IS NULL THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Se necesita propuesta vigente y dinero confirmado totalmente conciliado.'; END IF;
 IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.pag_vouchers vo USING(id_pago) JOIN public.cfg_estados_voucher e USING(id_estado_voucher) WHERE e.codigo='PENDIENTE' AND (p.id_venta=s.id_venta OR p.id_reserva=v_reserva.id_reserva OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 g WHERE g.id_pago=p.id_pago AND g.id_reserva=v_reserva.id_reserva))) THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Quedan comprobantes por resolver.'; END IF;
 IF p_accion='LEGAL' THEN
  IF z.fecha_autorizacion IS NOT NULL OR p_actor=li.id_revisor OR NOT coalesce(sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,p_evidencia,'SUSTENTO_CIERRE'),false) THEN RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Se requiere sustento privado de cierre y un revisor legal independiente.'; END IF;
  IF p_mecanismo IS NULL OR p_mecanismo NOT IN ('MUTUO_DISENSO','RESOLUCION_JUDICIAL','REQUERIMIENTO_NOTARIAL','CLAUSULA_RESOLUTORIA','CANCELACION_COMERCIAL','CADUCIDAD_SEPARACION') OR (v_es_caducidad AND p_mecanismo<>'CADUCIDAD_SEPARACION') OR (NOT v_es_caducidad AND p_mecanismo='CADUCIDAD_SEPARACION') OR (s.tipo_operacion='VENTA' AND (v_contrato.fecha_firma IS NOT NULL OR v_estado='CONTRATADA' OR EXISTS(SELECT 1 FROM public.cfg_estados_contrato WHERE id_estado_contrato=v_contrato.id_estado_contrato AND codigo IN ('VIGENTE','FINALIZADO'))) AND p_mecanismo='CANCELACION_COMERCIAL') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Seleccione el mecanismo jurídico acreditado.'; END IF;
  INSERT INTO public.crm_anulaciones_regularizacion(id_solicitud,huella_propuesta,huella_operacion,mecanismo,liberar_lote,id_evidencia_legal,id_revisor_legal)
  VALUES(p_solicitud,v_huella,v_operacion,p_mecanismo,coalesce(p_liberar,false) AND NOT v_es_caducidad,p_evidencia,p_actor)
  ON CONFLICT(id_solicitud) DO UPDATE SET huella_propuesta=excluded.huella_propuesta,huella_operacion=excluded.huella_operacion,mecanismo=excluded.mecanismo,liberar_lote=excluded.liberar_lote,id_evidencia_legal=excluded.id_evidencia_legal,id_revisor_legal=excluded.id_revisor_legal,fecha_legal=now();
  v_evento:='REGULARIZACION_LEGAL_ACREDITADA';
 ELSE
  IF z.id_solicitud IS NULL OR z.huella_propuesta<>v_huella OR z.huella_operacion<>v_operacion OR NOT sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,z.id_evidencia_legal,'SUSTENTO_CIERRE') OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_revisor_legal,'annulments.review_legal'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_revisor_legal,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_revisor_legal,'annulments.reject'::varchar),false) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Falta acreditación legal vigente.'; END IF;
  IF p_actor=z.id_revisor_legal THEN RAISE EXCEPTION 'DENEGADO|Debe intervenir un responsable independiente.'; END IF;
  IF p_accion='AUTORIZAR' THEN
   IF z.fecha_autorizacion IS NOT NULL OR p_actor=li.id_revisor THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La autorización ya existe o no es independiente.'; END IF;
   UPDATE public.crm_anulaciones_regularizacion SET id_autorizador=p_actor,fecha_autorizacion=now() WHERE id_solicitud=p_solicitud;
   v_evento:='LIQUIDACION_AUTORIZADA';
  ELSIF p_accion='LIQUIDAR' THEN
   IF z.fecha_autorizacion IS NULL OR z.fecha_liquidacion IS NOT NULL OR p_actor=z.id_autorizador OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_autorizador,'annulments.approve'::varchar),false) THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|Se requiere autorización y verificación financiera independiente.'; END IF;
   IF li.devolucion>0 THEN
    IF NOT sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,p_evidencia,'COMPROBANTE_DEVOLUCION') OR p_cuenta IS NULL OR p_fecha IS NULL OR p_fecha>v_fecha OR p_fecha<(z.fecha_autorizacion AT TIME ZONE 'America/Lima')::date OR length(v_ref) NOT BETWEEN 3 AND 100 THEN RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Acredite el reembolso realizado después de la autorización, con cuenta, fecha y referencia.'; END IF;
    SELECT e.hash_sha256,e.id_usuario_registro INTO v_hash,v_doc_actor FROM public.crm_anulaciones_evidencias_legales e WHERE e.id_evidencia=p_evidencia;
    IF v_doc_actor=p_actor THEN RAISE EXCEPTION 'DENEGADO|La comprobación del egreso exige un segundo usuario.'; END IF;
    PERFORM 1 FROM public.fin_cuentas_financieras c JOIN public.cfg_monedas m USING(id_moneda) WHERE c.id_cuenta_financiera=p_cuenta AND c.activo AND c.permite_egresos AND c.fecha_cierre IS NULL AND m.codigo=li.moneda AND c.codigo NOT ILIKE 'DEMO-%' FOR UPDATE OF c;
    IF NOT FOUND THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta de egreso no habilitada o moneda incorrecta.'; END IF;
    IF EXISTS(SELECT 1 FROM public.fin_movimientos m WHERE m.id_cuenta_financiera=p_cuenta AND lower(btrim(m.numero_operacion))=lower(v_ref)) OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion WHERE hash_pago=v_hash) THEN RAISE EXCEPTION 'OPERACION_DUPLICADA|La referencia o comprobante ya fue utilizado.'; END IF;
    SELECT c.id_categoria INTO STRICT v_categoria FROM public.fin_categorias c JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE c.codigo='DEVOLUCION_ANULACION' AND c.activo AND t.codigo='EGRESO';
    SELECT id_estado_movimiento_financiero INTO STRICT v_confirmado FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
    INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
    VALUES(v_categoria,p_cuenta,v_confirmado,'DEV-ANU-'||p_solicitud,li.devolucion,p_fecha::timestamp AT TIME ZONE 'America/Lima',v_ref,'Devolución acreditada de expediente ANU-'||lpad(p_solicitud::text,6,'0'),left(v_motivo,500),v_doc_actor,p_actor,now()) RETURNING id_movimiento INTO v_egreso;
   ELSE
    IF p_evidencia IS NOT NULL OR p_cuenta IS NOT NULL OR p_fecha IS NOT NULL OR v_ref<>'' THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Sin devolución no se registra egreso.'; END IF;
   END IF;
   UPDATE public.crm_anulaciones_regularizacion SET id_revisor_finanzas=p_actor,fecha_liquidacion=now(),id_evidencia_pago=p_evidencia,hash_pago=v_hash,id_movimiento=v_egreso WHERE id_solicitud=p_solicitud;
   v_evento:='LIQUIDACION_VERIFICADA';
  ELSIF p_accion='CERRAR' THEN
   IF z.fecha_liquidacion IS NULL OR z.id_revisor_finanzas=p_actor OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_revisor_finanzas,'annulments.review_finance'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_revisor_finanzas,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_revisor_finanzas,'annulments.reject'::varchar),false) THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Falta verificación financiera independiente.'; END IF;
   IF li.devolucion>0 AND (NOT sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,z.id_evidencia_pago,'COMPROBANTE_DEVOLUCION') OR NOT EXISTS(SELECT 1 FROM public.fin_movimientos f JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero) JOIN public.fin_categorias c USING(id_categoria) WHERE f.id_movimiento=z.id_movimiento AND e.codigo='CONFIRMADO' AND c.codigo='DEVOLUCION_ANULACION' AND f.monto=li.devolucion)) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|El egreso acreditado ya no está vigente.'; END IF;
   IF NOT v_es_caducidad THEN
    IF s.tipo_operacion='VENTA' THEN
     IF EXISTS(SELECT 1 FROM public.pag_cuotas c JOIN public.pag_planes_pago pp USING(id_plan_pago) JOIN public.cfg_estados_cuota ec USING(id_estado_cuota) WHERE pp.id_venta=s.id_venta AND pp.es_vigente AND ec.codigo<>'ANULADA' AND ((ec.codigo='PAGADA') IS DISTINCT FROM (coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE a.id_cuota=c.id_cuota AND a.activo AND e.codigo='CONFIRMADO'),0)>=c.monto_cuota))) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Existen cuotas con estado que no coincide con aplicaciones confirmadas.'; END IF;
     UPDATE public.pag_cuotas c SET id_estado_cuota=(SELECT id_estado_cuota FROM public.cfg_estados_cuota WHERE codigo='ANULADA' AND activo),fecha_actualizacion=now() FROM public.pag_planes_pago pp,public.cfg_estados_cuota ec WHERE c.id_plan_pago=pp.id_plan_pago AND pp.id_venta=s.id_venta AND pp.es_vigente AND ec.id_estado_cuota=c.id_estado_cuota AND ec.codigo IN ('PENDIENTE','PARCIAL','VENCIDA');
     UPDATE public.pag_planes_pago SET id_estado_plan_pago=(SELECT id_estado_plan_pago FROM public.cfg_estados_plan_pago WHERE codigo='RESUELTO' AND activo),es_vigente=false,fecha_cierre=now(),motivo_cierre=left(v_motivo,255),fecha_actualizacion=now() WHERE id_venta=s.id_venta AND es_vigente;
     UPDATE public.ven_contratos SET id_estado_contrato=(SELECT id_estado_contrato FROM public.cfg_estados_contrato WHERE codigo=CASE WHEN z.mecanismo='CANCELACION_COMERCIAL' THEN 'ANULADO' ELSE 'RESUELTO' END AND activo),fecha_actualizacion=now() WHERE id_contrato=v_contrato.id_contrato;
     UPDATE public.ven_ventas SET id_estado_venta=(SELECT id_estado_venta FROM public.cfg_estados_venta WHERE codigo='ANULADA' AND activo),fecha_actualizacion=now() WHERE id_venta=s.id_venta;
    END IF;
    IF v_reserva.id_reserva IS NOT NULL THEN
     UPDATE public.ven_reservas SET id_estado_reserva=(SELECT id_estado_reserva FROM public.cfg_estados_reserva WHERE codigo='CANCELADA' AND activo),fecha_actualizacion=now() WHERE id_reserva=v_reserva.id_reserva AND EXISTS(SELECT 1 FROM public.cfg_estados_reserva WHERE id_estado_reserva=v_reserva.id_estado_reserva AND codigo IN ('PENDIENTE','VIGENTE','CONVERTIDA'));
     UPDATE public.ven_separaciones_grupo_v1 SET estado='REQUIERE_REVISION' WHERE id_grupo IN (SELECT id_grupo FROM public.ven_separaciones_grupo_lotes_v1 WHERE id_reserva=v_reserva.id_reserva);
    END IF;
    SELECT codigo INTO v_lote_estado FROM public.cfg_estados_lote WHERE id_estado_lote=v_lote.id_estado_lote;
    IF v_lote.activo AND v_lote_estado IN ('RESERVADO','VENDIDO') AND NOT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_lote=v_lote.id_lote AND e.codigo<>'ANULADA') AND NOT EXISTS(SELECT 1 FROM public.ven_reservas r JOIN public.cfg_estados_reserva e USING(id_estado_reserva) WHERE r.id_lote=v_lote.id_lote AND e.codigo IN ('PENDIENTE','VIGENTE','CONVERTIDA')) THEN
     SELECT id_estado_lote INTO STRICT v_destino FROM public.cfg_estados_lote WHERE codigo=CASE WHEN z.liberar_lote AND (SELECT count(*) FROM public.inm_lotes_precios p JOIN public.cfg_monedas m USING(id_moneda) WHERE p.id_lote=v_lote.id_lote AND p.activo AND p.precio>0 AND p.fecha_desde<=now() AND (p.fecha_hasta IS NULL OR p.fecha_hasta>now()) AND m.activo AND trim(m.codigo)='PEN')=1 THEN 'DISPONIBLE' ELSE 'BLOQUEADO' END AND activo;
     UPDATE public.inm_lotes SET id_estado_lote=v_destino,fecha_actualizacion=now() WHERE id_lote=v_lote.id_lote;
     INSERT INTO public.inm_lotes_historial_estado(id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario) VALUES(v_lote.id_lote,v_lote.id_estado_lote,v_destino,left(v_motivo,255),now(),p_actor);
    END IF;
    UPDATE public.crm_solicitudes_anulacion SET estado='EJECUTADA',id_usuario_ejecucion=p_actor,fecha_ejecucion=now() WHERE id_solicitud=p_solicitud;
   END IF;
   UPDATE public.crm_anulaciones_regularizacion SET id_ejecutor=p_actor,fecha_cierre=now() WHERE id_solicitud=p_solicitud;
   v_evento:='REGULARIZACION_CERRADA';
  END IF;
 END IF;
 UPDATE public.crm_solicitudes_anulacion SET version=version+1,fecha_actualizacion=now() WHERE id_solicitud=p_solicitud;
 INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_venta,id_reserva,evento,origen,id_usuario_actor,motivo,impacto_financiero,detalles)
 VALUES(p_solicitud,s.tipo_operacion,s.id_venta,s.id_reserva,v_evento,'USUARIO',p_actor,v_motivo,v_resumen-'huella',jsonb_build_object('accion',p_accion,'evidencia',p_evidencia,'mecanismo',p_mecanismo,'liberarLote',p_liberar,'movimiento',v_egreso,'devolucion',li.devolucion,'retencion',li.retencion,'pagosConservados',true));
 RETURN jsonb_build_object('success',true,'idSolicitud',p_solicitud,'version',s.version+1,'mensaje','Paso de regularización registrado.');
END $function$;
COMMIT;
