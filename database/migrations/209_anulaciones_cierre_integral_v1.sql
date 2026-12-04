-- 209: decisión gerencial integral, sin egresos al instalar.
BEGIN;
CREATE OR REPLACE FUNCTION public.sp_crm_decidir_solicitud_anulacion_v1(p_actor bigint, p_solicitud bigint, p_version_esperada integer, p_accion character varying, p_justificacion text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_accion text := upper(btrim(coalesce(p_accion,'')));
    v_justificacion text := btrim(coalesce(p_justificacion,''));
    v_s public.crm_solicitudes_anulacion%ROWTYPE;
    v_estado_nuevo text;
    v_evento text;
    v_estado_operacion text;
    v_estado_contrato text;
    v_id_contrato bigint;
    v_reserva_venta bigint;
    v_operacion bigint;
    v_financiero_actual boolean := false;
    v_legal_actual boolean := false;
    v_tiene_pagos boolean := false;
    v_tiene_vouchers boolean := false;
    v_tiene_planes boolean := false;
    v_tiene_cuotas boolean := false;
    v_financiero boolean;
    v_legal boolean;
    v_requiere_decision boolean;
    v_revision_resultado text;
    v_revision_huella text;
    v_revision_usuario bigint;
    v_resumen_financiero jsonb;
    v_legal_revision public.crm_anulaciones_revisiones%ROWTYPE;
    v_legal_evidencia public.crm_anulaciones_evidencias_legales%ROWTYPE;
    v_legal_storage_id uuid;
    v_legal_storage_updated timestamptz;
    v_legal_storage_mime text;
    v_legal_storage_size bigint;
    v_legal_reviewer_activo boolean;
BEGIN
    IF p_actor IS NULL OR p_actor<=0
       OR p_solicitud IS NULL OR p_solicitud<=0
       OR p_version_esperada IS NULL OR p_version_esperada<=0
       OR v_accion NOT IN ('INICIAR_REVISION','DERIVAR_FINANZAS',
                           'DERIVAR_LEGAL','APROBAR','RECHAZAR')
       OR length(v_justificacion) NOT BETWEEN 20 AND 2000 THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Solicitud, version, accion o justificacion invalida (20-2000 caracteres).';
    END IF;

    -- Decisión mediante permisos efectivos; conservar las restricciones de independencia.
    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,CASE WHEN v_accion='RECHAZAR'
                 THEN 'annulments.reject'::varchar
                 ELSE 'annulments.approve'::varchar END),false)
       OR NOT EXISTS (
          SELECT 1 FROM public.seg_usuarios_roles ur
          JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
          WHERE ur.id_usuario=p_actor
            AND ur.activo AND ur.fecha_revocacion IS NULL
            AND rol.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
       ) THEN
        RAISE EXCEPTION 'DENEGADO|Se requiere permiso de aprobación o rechazo de anulaciones.';
    END IF;

    SELECT * INTO v_s FROM public.crm_solicitudes_anulacion
    WHERE id_solicitud=p_solicitud
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe la solicitud indicada.';
    END IF;

    IF v_s.version<>p_version_esperada THEN
        RAISE EXCEPTION 'VERSION_DESACTUALIZADA|La solicitud fue modificada; recargue antes de decidir.';
    END IF;

    IF v_s.estado NOT IN (
       'SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS','PENDIENTE_LEGAL'
    ) THEN
        RAISE EXCEPTION 'SOLICITUD_CERRADA|Esta solicitud no admite otra decision.';
    END IF;

    v_operacion:=coalesce(v_s.id_venta,v_s.id_reserva);

    IF NOT public.fn_crm_puede_consultar_operacion_anulacion_v1(
        p_actor,v_s.tipo_operacion,v_operacion) THEN
        RAISE EXCEPTION 'DENEGADO|La operacion no esta en el alcance autorizado.';
    END IF;

    -- Leer el estado actual: no se debe aprobar a partir de datos obsoletos.
    IF v_s.tipo_operacion='SEPARACION' THEN
        SELECT er.codigo
        INTO v_estado_operacion
        FROM public.ven_reservas r
        JOIN public.cfg_estados_reserva er ON er.id_estado_reserva=r.id_estado_reserva
        WHERE r.id_reserva=v_s.id_reserva;
    ELSE
        SELECT ev.codigo,v.id_reserva
        INTO v_estado_operacion,v_reserva_venta
        FROM public.ven_ventas v
        JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
        WHERE v.id_venta=v_s.id_venta;

        SELECT c.id_contrato,ec.codigo
        INTO v_id_contrato,v_estado_contrato
        FROM public.ven_contratos c
        JOIN public.cfg_estados_contrato ec
          ON ec.id_estado_contrato=c.id_estado_contrato
        WHERE c.id_venta=v_s.id_venta
        ORDER BY c.id_contrato DESC LIMIT 1;

        v_legal_actual:=v_estado_operacion='CONTRATADA'
          OR v_estado_contrato IN ('VIGENTE','RESUELTO','FINALIZADO')
          OR EXISTS (
             SELECT 1 FROM public.ven_contratos_aprobaciones ap
             JOIN public.ven_contratos c ON c.id_contrato=ap.id_contrato
             WHERE c.id_venta=v_s.id_venta AND ap.firma_revisada=true
          );
    END IF;

    -- Si alguien pagó tras la solicitud, el riesgo debe detectarse igualmente.
    SELECT EXISTS (
      SELECT 1 FROM public.pag_pagos p
      JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
      WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND (
         (v_s.id_reserva IS NOT NULL AND p.id_reserva=v_s.id_reserva)
         OR (v_s.id_venta IS NOT NULL AND
             (p.id_venta=v_s.id_venta
              OR (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta)))
      )) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_s.id_reserva,v_reserva_venta))) AND ep.codigo<>'ANULADO'
    ) INTO v_tiene_pagos;

    SELECT EXISTS (
      SELECT 1 FROM public.pag_vouchers vo
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
      JOIN public.pag_pagos p ON p.id_pago=vo.id_pago
      WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND (
         (v_s.id_reserva IS NOT NULL AND p.id_reserva=v_s.id_reserva)
         OR (v_s.id_venta IS NOT NULL AND
             (p.id_venta=v_s.id_venta
              OR (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta)))
      )) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_s.id_reserva,v_reserva_venta))) AND ev.codigo<>'RECHAZADO'
    ) INTO v_tiene_vouchers;

    SELECT EXISTS (
       SELECT 1 FROM public.pag_planes_pago pp
       WHERE v_s.id_venta IS NOT NULL AND pp.id_venta=v_s.id_venta
    ) INTO v_tiene_planes;

    SELECT EXISTS (
       SELECT 1 FROM public.pag_cuotas cu
       JOIN public.pag_planes_pago pp ON pp.id_plan_pago=cu.id_plan_pago
       WHERE v_s.id_venta IS NOT NULL AND pp.id_venta=v_s.id_venta
    ) INTO v_tiene_cuotas;

    v_financiero_actual:=v_tiene_pagos OR v_tiene_vouchers
                         OR v_tiene_planes OR v_tiene_cuotas;
    v_financiero:=v_s.requiere_revision_financiera OR v_financiero_actual OR (v_s.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_s.id_venta AND monto_pendiente_revision>0)) OR (v_s.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE id_venta=v_s.id_venta));
    v_legal:=v_s.requiere_revision_legal OR v_legal_actual OR (v_s.tipo_operacion='VENTA' AND v_financiero);

    IF EXISTS(SELECT 1 FROM public.crm_anulaciones_evidencias_legales e WHERE e.id_solicitud=p_solicitud AND e.detalles ? 'eliminacionPendiente') THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Complete la eliminación pendiente de documentos antes de continuar.'; END IF;
    IF v_accion='INICIAR_REVISION' THEN
        IF v_s.estado<>'SOLICITADA' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|Solo una solicitud nueva puede iniciarse en revision.';
        END IF;
        v_estado_nuevo:='EN_REVISION';
        v_evento:='REVISION_INICIADA';
    ELSIF v_accion='DERIVAR_FINANZAS' THEN
        IF v_s.estado='PENDIENTE_FINANZAS' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud ya esta pendiente de Finanzas.';
        END IF;
-- Mantener propuesta histórica; marcar la huella como invalidada para impedir reutilizarla.
  INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_venta,id_reserva,evento,origen,id_usuario_actor,motivo,detalles)
  SELECT l.id_solicitud,v_s.tipo_operacion,v_s.id_venta,v_s.id_reserva,'LIQUIDACION_OBSERVADA','USUARIO',p_actor,v_justificacion,jsonb_build_object('propuestaAnterior',to_jsonb(l)-'huella','autorizacionRevocada',false)
  FROM public.crm_anulaciones_liquidaciones l WHERE l.id_solicitud=p_solicitud AND l.huella NOT LIKE 'OBSERVADA:%';
  UPDATE public.crm_anulaciones_liquidaciones SET huella='OBSERVADA:'||huella WHERE id_solicitud=p_solicitud AND huella NOT LIKE 'OBSERVADA:%';
        v_financiero:=true;
        v_estado_nuevo:='PENDIENTE_FINANZAS';
        v_evento:='DERIVADA_FINANZAS';
    ELSIF v_accion='DERIVAR_LEGAL' THEN
        IF v_s.tipo_operacion<>'VENTA' THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La revision contractual corresponde a ventas.'; END IF;
        IF v_s.estado='PENDIENTE_LEGAL' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud ya esta pendiente de Legal.';
        END IF;
        v_legal:=true;
        v_estado_nuevo:='PENDIENTE_LEGAL';
        v_evento:='DERIVADA_LEGAL';
    ELSIF v_accion='APROBAR' THEN
        -- Gerencia puede aprobar una solicitud que registró; se conservan los dictámenes independientes y las demás comprobaciones.
        IF v_s.categoria_motivo='MORA_TRES_CUOTAS' AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_crm_mora_tres_cuotas_v1((now() AT TIME ZONE 'America/Lima')::date) a WHERE a.id_venta=v_s.id_venta) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La mora de tres cuotas ya no se cumple. Revise el expediente.'; END IF;
        IF v_s.estado NOT IN ('SOLICITADA','EN_REVISION') THEN
            RAISE EXCEPTION 'REVISION_OBLIGATORIA|No se puede aprobar una solicitud derivada sin cerrar formalmente su revision.';
        END IF;
        IF (
           (v_s.tipo_operacion='SEPARACION'
              AND v_estado_operacion NOT IN ('PENDIENTE','VIGENTE'))
           OR
           (v_s.tipo_operacion='VENTA'
              AND v_estado_operacion NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA'))
           OR v_estado_operacion IS NULL
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La operacion ya no admite anulacion.';
        END IF;
        IF v_s.tipo_operacion='SEPARACION' AND EXISTS (
          SELECT 1 FROM public.ven_ventas v
          JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
          WHERE v.id_reserva=v_s.id_reserva AND ev.codigo<>'ANULADA'
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separacion ya esta asociada a una venta activa.';
        END IF;
        -- El expediente conserva el indicador de que requirió revisión.
        -- Para aprobar se exige un dictamen financiero conforme, vigente y
        -- emitido por un usuario distinto del gerente que decide.
        IF v_financiero THEN
            SELECT r.resultado,r.detalle_revision->>'huella',r.id_usuario_revisor
            INTO v_revision_resultado,v_revision_huella,v_revision_usuario
            FROM public.crm_anulaciones_revisiones r
            WHERE r.id_solicitud=v_s.id_solicitud
              AND r.tipo_revision='FINANCIERA'
            ORDER BY r.fecha_revision DESC,r.id_revision DESC
            LIMIT 1;

            IF v_revision_resultado IS DISTINCT FROM 'CONFORME'
               OR v_revision_usuario IS NULL
               OR v_revision_usuario=p_actor THEN
                RAISE EXCEPTION 'REVISION_OBLIGATORIA|Se requiere dictamen financiero conforme e independiente.';
            END IF;

            v_resumen_financiero :=
                public.fn_crm_resumen_financiero_anulacion_v1(
                    v_s.tipo_operacion,v_operacion);

            IF v_revision_huella IS DISTINCT FROM (v_resumen_financiero->>'huella')
               OR (v_resumen_financiero->>'declaracionesPendientes')::bigint>0
               OR (v_resumen_financiero->>'desglosesPendientes')::bigint>0
               OR (v_resumen_financiero->>'importeEnRevision')::numeric>0
               OR (v_resumen_financiero->>'importeConfirmado')::numeric IS DISTINCT FROM (v_resumen_financiero->>'importeConciliado')::numeric
               OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(v_revision_usuario,'annulments.review_finance'::varchar),false)
               OR coalesce(public.fn_usuario_tiene_permiso_seguridad(v_revision_usuario,'annulments.approve'::varchar),false)
               OR coalesce(public.fn_usuario_tiene_permiso_seguridad(v_revision_usuario,'annulments.reject'::varchar),false)
            THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La situación financiera o los permisos del revisor cambiaron.'; END IF;
            IF (v_resumen_financiero->>'pagosHistoricos')::bigint>0 OR (v_resumen_financiero->>'vouchersHistoricos')::bigint>0 OR (v_resumen_financiero->>'comprobantesVenta')::bigint>0 OR (v_resumen_financiero->>'planesHistoricos')::bigint>0 THEN
              IF sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,v_resumen_financiero) IS NULL
                 OR (SELECT r.detalle_revision->>'huellaPropuesta' FROM public.crm_anulaciones_revisiones r WHERE r.id_solicitud=p_solicitud AND r.tipo_revision='FINANCIERA' ORDER BY r.id_revision DESC LIMIT 1) IS DISTINCT FROM sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,v_resumen_financiero)
              THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La propuesta de liquidación debe estar revisada y vigente.'; END IF;
            END IF;
        END IF;

        -- Solo un dictamen jurídico favorable, vigente e independiente
        -- habilita la aprobación; no ejecuta la anulación.
        IF v_legal THEN
            SELECT * INTO v_legal_revision
            FROM public.crm_anulaciones_revisiones r
            WHERE r.id_solicitud=v_s.id_solicitud
              AND r.tipo_revision='LEGAL'
            ORDER BY r.fecha_revision DESC,r.id_revision DESC
            LIMIT 1;

            IF NOT FOUND OR v_legal_revision.resultado<>'CONFORME'
               OR v_legal_revision.id_usuario_revisor=p_actor
               OR v_legal_revision.referencia_evidencia IS NULL
               OR v_legal_revision.referencia_evidencia !~ '^[0-9]+$' THEN
                RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|Se requiere dictamen jurídico conforme e independiente.';
            END IF;

            SELECT (
                coalesce(public.fn_usuario_tiene_permiso_seguridad(
                    v_legal_revision.id_usuario_revisor,'annulments.review_legal'::varchar),false)
                AND EXISTS(
                    SELECT 1 FROM public.seg_usuarios_roles ur
                    JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
                    WHERE ur.id_usuario=v_legal_revision.id_usuario_revisor
                      AND ur.activo AND ur.fecha_revocacion IS NULL
                      AND rol.activo AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_legal'::varchar),false)
                )
                AND NOT EXISTS(
                    SELECT 1 FROM public.seg_usuarios_roles ur
                    JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
                    WHERE ur.id_usuario=v_legal_revision.id_usuario_revisor
                      AND ur.activo AND ur.fecha_revocacion IS NULL
                      AND rol.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
                )
            ) INTO v_legal_reviewer_activo;

            IF NOT coalesce(v_legal_reviewer_activo,false)
               OR v_legal_revision.id_usuario_revisor=v_s.id_usuario_solicitante THEN
                RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|El revisor jurídico ya no está autorizado o es incompatible.';
            END IF;

            SELECT * INTO v_legal_evidencia
            FROM public.crm_anulaciones_evidencias_legales e
            WHERE e.id_evidencia=v_legal_revision.referencia_evidencia::bigint
              AND e.id_solicitud=v_s.id_solicitud;

            IF NOT FOUND OR
               v_legal_evidencia.tipo_documento NOT IN ('INFORME_LEGAL','ACUERDO_RESOLUCION','SUSTENTO_CIERRE')
               OR v_legal_revision.detalle_revision->>'idContrato' IS DISTINCT FROM
                   v_id_contrato::text
               OR v_legal_revision.detalle_revision->>'huellaPropuesta' IS DISTINCT FROM sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,public.fn_crm_resumen_financiero_anulacion_v1(v_s.tipo_operacion,v_operacion))
                OR v_legal_revision.detalle_revision->>'estadoContrato' IS DISTINCT FROM
                   v_estado_contrato
               OR v_legal_revision.detalle_revision->>'estadoVenta' IS DISTINCT FROM
                   v_estado_operacion
               OR v_legal_revision.detalle_revision->>'sha256' IS DISTINCT FROM
                   btrim(v_legal_evidencia.hash_sha256)
               OR v_legal_revision.detalle_revision->>'storageObjectId' IS DISTINCT FROM
                   v_legal_evidencia.storage_object_id::text
               OR (v_legal_revision.detalle_revision->>'storageUpdatedAt')::timestamptz
                   IS DISTINCT FROM v_legal_evidencia.storage_updated_at THEN
                RAISE EXCEPTION 'REVISION_LEGAL_DESACTUALIZADA|El documento, venta o contrato cambió desde el dictamen.';
            END IF;

            SELECT o.id,o.updated_at,o.metadata->>'mimetype',
                   CASE WHEN (o.metadata->>'size') ~ '^[0-9]+$'
                     THEN (o.metadata->>'size')::bigint ELSE NULL END
            INTO v_legal_storage_id,v_legal_storage_updated,
                 v_legal_storage_mime,v_legal_storage_size
            FROM storage.objects o
            WHERE o.bucket_id=v_legal_evidencia.bucket
              AND o.name=v_legal_evidencia.clave_archivo;

            IF v_legal_storage_id IS DISTINCT FROM v_legal_evidencia.storage_object_id
               OR v_legal_storage_updated IS DISTINCT FROM v_legal_evidencia.storage_updated_at
               OR v_legal_storage_mime IS DISTINCT FROM v_legal_evidencia.mime OR v_legal_evidencia.detalles ? 'eliminacionPendiente'
               OR v_legal_storage_size IS DISTINCT FROM v_legal_evidencia.tamano_bytes THEN
                RAISE EXCEPTION 'REVISION_LEGAL_DESACTUALIZADA|El PDF legal fue reemplazado o retirado.';
            END IF;
        END IF;
        v_estado_nuevo:='APROBADA';
        v_evento:='SOLICITUD_APROBADA';
    ELSE
        v_estado_nuevo:='RECHAZADA';
        v_evento:='SOLICITUD_RECHAZADA';
    END IF;

    v_requiere_decision:=v_estado_nuevo IN ('APROBADA','RECHAZADA');

    UPDATE public.crm_solicitudes_anulacion
    SET estado=v_estado_nuevo,
        requiere_revision_financiera=v_financiero,
        requiere_revision_legal=v_legal,
        id_usuario_decision=CASE WHEN v_requiere_decision
                                 THEN p_actor ELSE id_usuario_decision END,
        fecha_decision=CASE WHEN v_requiere_decision
                            THEN now() ELSE fecha_decision END,
        justificacion_decision=CASE WHEN v_requiere_decision
                                    THEN v_justificacion ELSE justificacion_decision END,
        fecha_actualizacion=now(),
        version=version+1
    WHERE id_solicitud=v_s.id_solicitud AND version=p_version_esperada;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'VERSION_DESACTUALIZADA|No se pudo actualizar la solicitud.';
    END IF;

    INSERT INTO public.crm_anulaciones_historial (
      id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,
      evento,origen,id_usuario_actor,motivo,
      estado_anterior_operacion,estado_nuevo_operacion,
      estados_antes,estados_despues,impacto_financiero,detalles
    ) VALUES (
      v_s.id_solicitud,v_s.tipo_operacion,v_s.id_reserva,v_s.id_venta,
      v_id_contrato,v_evento,'USUARIO',p_actor,v_justificacion,
      v_estado_operacion,v_estado_operacion,
      jsonb_build_object('operacion',v_estado_operacion,
                         'solicitud',v_s.estado,
                         'version',v_s.version),
      jsonb_build_object('operacion',v_estado_operacion,
                         'solicitud',v_estado_nuevo,
                         'version',v_s.version+1),
      jsonb_build_object('requiereRevisionFinanciera',v_financiero,
                         'pagos',v_tiene_pagos,
                         'vouchers',v_tiene_vouchers,
                         'planes',v_tiene_planes,
                         'cuotas',v_tiene_cuotas),
      jsonb_build_object('accion',v_accion,
                         'requiereRevisionLegal',v_legal,
                         'estadoContrato',v_estado_contrato,
                         'ejecucionRealizada',false)
    );

    RETURN jsonb_build_object(
      'success',true,'idSolicitud',v_s.id_solicitud,
      'estadoAnterior',v_s.estado,'estadoSolicitud',v_estado_nuevo,
      'version',v_s.version+1,
      'requiereRevisionFinanciera',v_financiero,
      'requiereRevisionLegal',v_legal,
      'operacionModificada',false,
      'mensaje','Decision registrada; no se modifico la operacion comercial.'
    );
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_aprobar_anulacion_integral_v1(p_actor bigint, p_solicitud bigint, p_version_esperada integer, p_accion character varying, p_justificacion text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_accion text := upper(btrim(coalesce(p_accion,'')));
    v_justificacion text := btrim(coalesce(p_justificacion,''));
    v_s public.crm_solicitudes_anulacion%ROWTYPE;
    v_estado_nuevo text;
    v_evento text;
    v_estado_operacion text;
    v_estado_contrato text;
    v_id_contrato bigint;
    v_reserva_venta bigint;
    v_operacion bigint;
    v_financiero_actual boolean := false;
    v_legal_actual boolean := false;
    v_tiene_pagos boolean := false;
    v_tiene_vouchers boolean := false;
    v_tiene_planes boolean := false;
    v_tiene_cuotas boolean := false;
    v_financiero boolean;
    v_legal boolean;
    v_requiere_decision boolean;
    v_revision_resultado text;
    v_revision_huella text;
    v_revision_usuario bigint;
    v_resumen_financiero jsonb;
    v_legal_revision public.crm_anulaciones_revisiones%ROWTYPE;
    v_legal_evidencia public.crm_anulaciones_evidencias_legales%ROWTYPE;
    v_legal_storage_id uuid;
    v_legal_storage_updated timestamptz;
    v_legal_storage_mime text;
    v_legal_storage_size bigint;
    v_legal_reviewer_activo boolean;
BEGIN
    IF p_actor IS NULL OR p_actor<=0
       OR p_solicitud IS NULL OR p_solicitud<=0
       OR p_version_esperada IS NULL OR p_version_esperada<=0
       OR v_accion NOT IN ('INICIAR_REVISION','DERIVAR_FINANZAS',
                           'DERIVAR_LEGAL','APROBAR','RECHAZAR')
       OR length(v_justificacion) NOT BETWEEN 20 AND 2000 THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Solicitud, version, accion o justificacion invalida (20-2000 caracteres).';
    END IF;

    -- Decisión mediante permisos efectivos; conservar las restricciones de independencia.
    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,CASE WHEN v_accion='RECHAZAR'
                 THEN 'annulments.reject'::varchar
                 ELSE 'annulments.approve'::varchar END),false)
       OR NOT EXISTS (
          SELECT 1 FROM public.seg_usuarios_roles ur
          JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
          WHERE ur.id_usuario=p_actor
            AND ur.activo AND ur.fecha_revocacion IS NULL
            AND rol.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
       ) THEN
        RAISE EXCEPTION 'DENEGADO|Se requiere permiso de aprobación o rechazo de anulaciones.';
    END IF;

    SELECT * INTO v_s FROM public.crm_solicitudes_anulacion
    WHERE id_solicitud=p_solicitud
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe la solicitud indicada.';
    END IF;

    IF v_s.version<>p_version_esperada THEN
        RAISE EXCEPTION 'VERSION_DESACTUALIZADA|La solicitud fue modificada; recargue antes de decidir.';
    END IF;

    IF v_s.estado NOT IN (
       'SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS','PENDIENTE_LEGAL','APROBADA'
    ) THEN
        RAISE EXCEPTION 'SOLICITUD_CERRADA|Esta solicitud no admite otra decision.';
    END IF;

    v_operacion:=coalesce(v_s.id_venta,v_s.id_reserva);

    IF NOT public.fn_crm_puede_consultar_operacion_anulacion_v1(
        p_actor,v_s.tipo_operacion,v_operacion) THEN
        RAISE EXCEPTION 'DENEGADO|La operacion no esta en el alcance autorizado.';
    END IF;

    -- Leer el estado actual: no se debe aprobar a partir de datos obsoletos.
    IF v_s.tipo_operacion='SEPARACION' THEN
        SELECT er.codigo
        INTO v_estado_operacion
        FROM public.ven_reservas r
        JOIN public.cfg_estados_reserva er ON er.id_estado_reserva=r.id_estado_reserva
        WHERE r.id_reserva=v_s.id_reserva;
    ELSE
        SELECT ev.codigo,v.id_reserva
        INTO v_estado_operacion,v_reserva_venta
        FROM public.ven_ventas v
        JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
        WHERE v.id_venta=v_s.id_venta;

        SELECT c.id_contrato,ec.codigo
        INTO v_id_contrato,v_estado_contrato
        FROM public.ven_contratos c
        JOIN public.cfg_estados_contrato ec
          ON ec.id_estado_contrato=c.id_estado_contrato
        WHERE c.id_venta=v_s.id_venta
        ORDER BY c.id_contrato DESC LIMIT 1;

        v_legal_actual:=v_estado_operacion='CONTRATADA'
          OR v_estado_contrato IN ('VIGENTE','RESUELTO','FINALIZADO')
          OR EXISTS (
             SELECT 1 FROM public.ven_contratos_aprobaciones ap
             JOIN public.ven_contratos c ON c.id_contrato=ap.id_contrato
             WHERE c.id_venta=v_s.id_venta AND ap.firma_revisada=true
          );
    END IF;

    -- Si alguien pagó tras la solicitud, el riesgo debe detectarse igualmente.
    SELECT EXISTS (
      SELECT 1 FROM public.pag_pagos p
      JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
      WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND (
         (v_s.id_reserva IS NOT NULL AND p.id_reserva=v_s.id_reserva)
         OR (v_s.id_venta IS NOT NULL AND
             (p.id_venta=v_s.id_venta
              OR (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta)))
      )) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_s.id_reserva,v_reserva_venta))) AND ep.codigo<>'ANULADO'
    ) INTO v_tiene_pagos;

    SELECT EXISTS (
      SELECT 1 FROM public.pag_vouchers vo
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
      JOIN public.pag_pagos p ON p.id_pago=vo.id_pago
      WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND (
         (v_s.id_reserva IS NOT NULL AND p.id_reserva=v_s.id_reserva)
         OR (v_s.id_venta IS NOT NULL AND
             (p.id_venta=v_s.id_venta
              OR (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta)))
      )) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_s.id_reserva,v_reserva_venta))) AND ev.codigo<>'RECHAZADO'
    ) INTO v_tiene_vouchers;

    SELECT EXISTS (
       SELECT 1 FROM public.pag_planes_pago pp
       WHERE v_s.id_venta IS NOT NULL AND pp.id_venta=v_s.id_venta
    ) INTO v_tiene_planes;

    SELECT EXISTS (
       SELECT 1 FROM public.pag_cuotas cu
       JOIN public.pag_planes_pago pp ON pp.id_plan_pago=cu.id_plan_pago
       WHERE v_s.id_venta IS NOT NULL AND pp.id_venta=v_s.id_venta
    ) INTO v_tiene_cuotas;

    v_financiero_actual:=v_tiene_pagos OR v_tiene_vouchers
                         OR v_tiene_planes OR v_tiene_cuotas;
    v_financiero:=v_s.requiere_revision_financiera OR v_financiero_actual OR (v_s.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_s.id_venta AND monto_pendiente_revision>0)) OR (v_s.tipo_operacion='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE id_venta=v_s.id_venta));
    v_legal:=v_s.requiere_revision_legal OR v_legal_actual OR (v_s.tipo_operacion='VENTA' AND v_financiero);

    IF EXISTS(SELECT 1 FROM public.crm_anulaciones_evidencias_legales e WHERE e.id_solicitud=p_solicitud AND e.detalles ? 'eliminacionPendiente') THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Complete la eliminación pendiente de documentos antes de continuar.'; END IF;
    IF v_accion='INICIAR_REVISION' THEN
        IF v_s.estado<>'SOLICITADA' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|Solo una solicitud nueva puede iniciarse en revision.';
        END IF;
        v_estado_nuevo:='EN_REVISION';
        v_evento:='REVISION_INICIADA';
    ELSIF v_accion='DERIVAR_FINANZAS' THEN
        IF v_s.estado='PENDIENTE_FINANZAS' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud ya esta pendiente de Finanzas.';
        END IF;
-- Mantener propuesta histórica; marcar la huella como invalidada para impedir reutilizarla.
  INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_venta,id_reserva,evento,origen,id_usuario_actor,motivo,detalles)
  SELECT l.id_solicitud,v_s.tipo_operacion,v_s.id_venta,v_s.id_reserva,'LIQUIDACION_OBSERVADA','USUARIO',p_actor,v_justificacion,jsonb_build_object('propuestaAnterior',to_jsonb(l)-'huella','autorizacionRevocada',false)
  FROM public.crm_anulaciones_liquidaciones l WHERE l.id_solicitud=p_solicitud AND l.huella NOT LIKE 'OBSERVADA:%';
  UPDATE public.crm_anulaciones_liquidaciones SET huella='OBSERVADA:'||huella WHERE id_solicitud=p_solicitud AND huella NOT LIKE 'OBSERVADA:%';
        v_financiero:=true;
        v_estado_nuevo:='PENDIENTE_FINANZAS';
        v_evento:='DERIVADA_FINANZAS';
    ELSIF v_accion='DERIVAR_LEGAL' THEN
        IF v_s.tipo_operacion<>'VENTA' THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La revision contractual corresponde a ventas.'; END IF;
        IF v_s.estado='PENDIENTE_LEGAL' THEN
            RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud ya esta pendiente de Legal.';
        END IF;
        v_legal:=true;
        v_estado_nuevo:='PENDIENTE_LEGAL';
        v_evento:='DERIVADA_LEGAL';
    ELSIF v_accion='APROBAR' THEN
        -- Gerencia puede aprobar una solicitud que registró; se conservan los dictámenes independientes y las demás comprobaciones.
        IF v_s.categoria_motivo='MORA_TRES_CUOTAS' AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_crm_mora_tres_cuotas_v1((now() AT TIME ZONE 'America/Lima')::date) a WHERE a.id_venta=v_s.id_venta) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La mora de tres cuotas ya no se cumple. Revise el expediente.'; END IF;
        IF v_s.estado NOT IN ('SOLICITADA','EN_REVISION','APROBADA') THEN
            RAISE EXCEPTION 'REVISION_OBLIGATORIA|No se puede aprobar una solicitud derivada sin cerrar formalmente su revision.';
        END IF;
        IF (
           (v_s.tipo_operacion='SEPARACION'
              AND v_estado_operacion NOT IN ('PENDIENTE','VIGENTE'))
           OR
           (v_s.tipo_operacion='VENTA'
              AND v_estado_operacion NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA'))
           OR v_estado_operacion IS NULL
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La operacion ya no admite anulacion.';
        END IF;
        IF v_s.tipo_operacion='SEPARACION' AND EXISTS (
          SELECT 1 FROM public.ven_ventas v
          JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
          WHERE v.id_reserva=v_s.id_reserva AND ev.codigo<>'ANULADA'
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separacion ya esta asociada a una venta activa.';
        END IF;
        -- El expediente conserva el indicador de que requirió revisión.
        -- Para aprobar se exige un dictamen financiero conforme, vigente y
        -- emitido por un usuario distinto del gerente que decide.
        IF v_financiero THEN
            SELECT r.resultado,r.detalle_revision->>'huella',r.id_usuario_revisor
            INTO v_revision_resultado,v_revision_huella,v_revision_usuario
            FROM public.crm_anulaciones_revisiones r
            WHERE r.id_solicitud=v_s.id_solicitud
              AND r.tipo_revision='FINANCIERA'
            ORDER BY r.fecha_revision DESC,r.id_revision DESC
            LIMIT 1;

            IF v_revision_resultado IS DISTINCT FROM 'CONFORME'
               OR v_revision_usuario IS NULL
               OR v_revision_usuario=p_actor THEN
                RAISE EXCEPTION 'REVISION_OBLIGATORIA|Se requiere dictamen financiero conforme e independiente.';
            END IF;

            v_resumen_financiero :=
                public.fn_crm_resumen_financiero_anulacion_v1(
                    v_s.tipo_operacion,v_operacion);

            IF v_revision_huella IS DISTINCT FROM (v_resumen_financiero->>'huella')
               OR (v_resumen_financiero->>'declaracionesPendientes')::bigint>0
               OR (v_resumen_financiero->>'desglosesPendientes')::bigint>0
               OR (v_resumen_financiero->>'importeEnRevision')::numeric>0
               OR (v_resumen_financiero->>'importeConfirmado')::numeric IS DISTINCT FROM (v_resumen_financiero->>'importeConciliado')::numeric
               OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(v_revision_usuario,'annulments.review_finance'::varchar),false)
               OR coalesce(public.fn_usuario_tiene_permiso_seguridad(v_revision_usuario,'annulments.approve'::varchar),false)
               OR coalesce(public.fn_usuario_tiene_permiso_seguridad(v_revision_usuario,'annulments.reject'::varchar),false)
            THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La situación financiera o los permisos del revisor cambiaron.'; END IF;
            IF (v_resumen_financiero->>'pagosHistoricos')::bigint>0 OR (v_resumen_financiero->>'vouchersHistoricos')::bigint>0 OR (v_resumen_financiero->>'comprobantesVenta')::bigint>0 OR (v_resumen_financiero->>'planesHistoricos')::bigint>0 THEN
              IF sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,v_resumen_financiero) IS NULL
                 OR (SELECT r.detalle_revision->>'huellaPropuesta' FROM public.crm_anulaciones_revisiones r WHERE r.id_solicitud=p_solicitud AND r.tipo_revision='FINANCIERA' ORDER BY r.id_revision DESC LIMIT 1) IS DISTINCT FROM sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,v_resumen_financiero)
              THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La propuesta de liquidación debe estar revisada y vigente.'; END IF;
            END IF;
        END IF;

        -- Solo un dictamen jurídico favorable, vigente e independiente
        -- habilita la aprobación; no ejecuta la anulación.
        IF v_legal THEN
            SELECT * INTO v_legal_revision
            FROM public.crm_anulaciones_revisiones r
            WHERE r.id_solicitud=v_s.id_solicitud
              AND r.tipo_revision='LEGAL'
            ORDER BY r.fecha_revision DESC,r.id_revision DESC
            LIMIT 1;

            IF NOT FOUND OR v_legal_revision.resultado<>'CONFORME'
               OR v_legal_revision.id_usuario_revisor=p_actor
               OR v_legal_revision.referencia_evidencia IS NULL
               OR v_legal_revision.referencia_evidencia !~ '^[0-9]+$' THEN
                RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|Se requiere dictamen jurídico conforme e independiente.';
            END IF;

            SELECT (
                coalesce(public.fn_usuario_tiene_permiso_seguridad(
                    v_legal_revision.id_usuario_revisor,'annulments.review_legal'::varchar),false)
                AND EXISTS(
                    SELECT 1 FROM public.seg_usuarios_roles ur
                    JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
                    WHERE ur.id_usuario=v_legal_revision.id_usuario_revisor
                      AND ur.activo AND ur.fecha_revocacion IS NULL
                      AND rol.activo AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_legal'::varchar),false)
                )
                AND NOT EXISTS(
                    SELECT 1 FROM public.seg_usuarios_roles ur
                    JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
                    WHERE ur.id_usuario=v_legal_revision.id_usuario_revisor
                      AND ur.activo AND ur.fecha_revocacion IS NULL
                      AND rol.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
                )
            ) INTO v_legal_reviewer_activo;

            IF NOT coalesce(v_legal_reviewer_activo,false)
               OR v_legal_revision.id_usuario_revisor=v_s.id_usuario_solicitante THEN
                RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|El revisor jurídico ya no está autorizado o es incompatible.';
            END IF;

            SELECT * INTO v_legal_evidencia
            FROM public.crm_anulaciones_evidencias_legales e
            WHERE e.id_evidencia=v_legal_revision.referencia_evidencia::bigint
              AND e.id_solicitud=v_s.id_solicitud;

            IF NOT FOUND OR
               v_legal_evidencia.tipo_documento NOT IN ('INFORME_LEGAL','ACUERDO_RESOLUCION','SUSTENTO_CIERRE')
               OR v_legal_revision.detalle_revision->>'idContrato' IS DISTINCT FROM
                   v_id_contrato::text
               OR v_legal_revision.detalle_revision->>'huellaPropuesta' IS DISTINCT FROM sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,public.fn_crm_resumen_financiero_anulacion_v1(v_s.tipo_operacion,v_operacion))
                OR v_legal_revision.detalle_revision->>'estadoContrato' IS DISTINCT FROM
                   v_estado_contrato
               OR v_legal_revision.detalle_revision->>'estadoVenta' IS DISTINCT FROM
                   v_estado_operacion
               OR v_legal_revision.detalle_revision->>'sha256' IS DISTINCT FROM
                   btrim(v_legal_evidencia.hash_sha256)
               OR v_legal_revision.detalle_revision->>'storageObjectId' IS DISTINCT FROM
                   v_legal_evidencia.storage_object_id::text
               OR (v_legal_revision.detalle_revision->>'storageUpdatedAt')::timestamptz
                   IS DISTINCT FROM v_legal_evidencia.storage_updated_at THEN
                RAISE EXCEPTION 'REVISION_LEGAL_DESACTUALIZADA|El documento, venta o contrato cambió desde el dictamen.';
            END IF;

            SELECT o.id,o.updated_at,o.metadata->>'mimetype',
                   CASE WHEN (o.metadata->>'size') ~ '^[0-9]+$'
                     THEN (o.metadata->>'size')::bigint ELSE NULL END
            INTO v_legal_storage_id,v_legal_storage_updated,
                 v_legal_storage_mime,v_legal_storage_size
            FROM storage.objects o
            WHERE o.bucket_id=v_legal_evidencia.bucket
              AND o.name=v_legal_evidencia.clave_archivo;

            IF v_legal_storage_id IS DISTINCT FROM v_legal_evidencia.storage_object_id
               OR v_legal_storage_updated IS DISTINCT FROM v_legal_evidencia.storage_updated_at
               OR v_legal_storage_mime IS DISTINCT FROM v_legal_evidencia.mime OR v_legal_evidencia.detalles ? 'eliminacionPendiente'
               OR v_legal_storage_size IS DISTINCT FROM v_legal_evidencia.tamano_bytes THEN
                RAISE EXCEPTION 'REVISION_LEGAL_DESACTUALIZADA|El PDF legal fue reemplazado o retirado.';
            END IF;
        END IF;
        v_estado_nuevo:='APROBADA';
        v_evento:='SOLICITUD_APROBADA';
    ELSE
        v_estado_nuevo:='RECHAZADA';
        v_evento:='SOLICITUD_RECHAZADA';
    END IF;

    v_requiere_decision:=v_estado_nuevo IN ('APROBADA','RECHAZADA');

    UPDATE public.crm_solicitudes_anulacion
    SET estado=v_estado_nuevo,
        requiere_revision_financiera=v_financiero,
        requiere_revision_legal=v_legal,
        id_usuario_decision=CASE WHEN v_requiere_decision
                                 THEN p_actor ELSE id_usuario_decision END,
        fecha_decision=CASE WHEN v_requiere_decision
                            THEN now() ELSE fecha_decision END,
        justificacion_decision=CASE WHEN v_requiere_decision
                                    THEN v_justificacion ELSE justificacion_decision END,
        fecha_actualizacion=now(),
        version=version+1
    WHERE id_solicitud=v_s.id_solicitud AND version=p_version_esperada;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'VERSION_DESACTUALIZADA|No se pudo actualizar la solicitud.';
    END IF;

    INSERT INTO public.crm_anulaciones_historial (
      id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,
      evento,origen,id_usuario_actor,motivo,
      estado_anterior_operacion,estado_nuevo_operacion,
      estados_antes,estados_despues,impacto_financiero,detalles
    ) VALUES (
      v_s.id_solicitud,v_s.tipo_operacion,v_s.id_reserva,v_s.id_venta,
      v_id_contrato,v_evento,'USUARIO',p_actor,v_justificacion,
      v_estado_operacion,v_estado_operacion,
      jsonb_build_object('operacion',v_estado_operacion,
                         'solicitud',v_s.estado,
                         'version',v_s.version),
      jsonb_build_object('operacion',v_estado_operacion,
                         'solicitud',v_estado_nuevo,
                         'version',v_s.version+1),
      jsonb_build_object('requiereRevisionFinanciera',v_financiero,
                         'pagos',v_tiene_pagos,
                         'vouchers',v_tiene_vouchers,
                         'planes',v_tiene_planes,
                         'cuotas',v_tiene_cuotas),
      jsonb_build_object('accion',v_accion,
                         'requiereRevisionLegal',v_legal,
                         'estadoContrato',v_estado_contrato,
                         'ejecucionRealizada',false)
    );

    RETURN jsonb_build_object(
      'success',true,'idSolicitud',v_s.id_solicitud,
      'estadoAnterior',v_s.estado,'estadoSolicitud',v_estado_nuevo,
      'version',v_s.version+1,
      'requiereRevisionFinanciera',v_financiero,
      'requiereRevisionLegal',v_legal,
      'operacionModificada',false,
      'mensaje','Decision registrada; no se modifico la operacion comercial.'
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_autorizar_carga_evidencia_legal_v1(p_actor bigint, p_solicitud bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_s public.crm_solicitudes_anulacion%ROWTYPE;
BEGIN
  IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Actor o solicitud invalida.';
  END IF;

  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
      p_actor,'annulments.approve'::varchar),false)
     OR NOT EXISTS (
        SELECT 1 FROM public.seg_usuarios_roles ur
        JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
        WHERE ur.id_usuario=p_actor AND ur.activo
          AND ur.fecha_revocacion IS NULL AND rol.activo
          AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
     ) THEN
      RAISE EXCEPTION 'DENEGADO|Se requiere permiso de aprobación para adjuntar evidencias legales.';
  END IF;

  SELECT * INTO v_s FROM public.crm_solicitudes_anulacion
  WHERE id_solicitud=p_solicitud;

  IF NOT FOUND OR NOT ((v_s.estado='PENDIENTE_LEGAL' AND v_s.tipo_operacion='VENTA' AND v_s.requiere_revision_legal) OR v_s.estado IN ('EN_REVISION','APROBADA','SOLICITADA') OR (v_s.estado='EJECUTADA' AND v_s.categoria_motivo='PLAZO_VENCIDO' AND v_s.requiere_revision_financiera)) OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion x WHERE x.id_solicitud=p_solicitud AND x.fecha_cierre IS NOT NULL) THEN
     RAISE EXCEPTION 'SOLICITUD_NO_ADMISIBLE|Solo ventas pendientes de revision legal admiten esta carga.';
  END IF;

  IF NOT public.fn_crm_puede_consultar_operacion_anulacion_v1(
      p_actor,v_s.tipo_operacion,coalesce(v_s.id_venta,v_s.id_reserva)) THEN
     RAISE EXCEPTION 'DENEGADO|Operacion fuera del alcance autorizado.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets b
    WHERE b.id='anulaciones-legales-private'
      AND b.public=false AND b.file_size_limit=10485760
      AND b.allowed_mime_types @> ARRAY['application/pdf','image/jpeg','image/png','image/webp']::text[]
  ) THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Storage legal privado no disponible.';
  END IF;

  RETURN jsonb_build_object(
    'autorizado',true,
    'idSolicitud',p_solicitud,
    'idVenta',v_s.id_venta,
    'bucket','anulaciones-legales-private',
    'prefijo','expedientes/'||p_solicitud::text||'/',
    'tipoMime','application/pdf',
    'maxBytes',10485760,
    'estadoSolicitud',v_s.estado,
    'mensaje','Carga privada autorizada; la evidencia no queda aprobada por subirla.'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_crm_puede_acceder_expediente_legal_v1(p_actor bigint, p_solicitud bigint)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
SELECT coalesce((
 SELECT (
   (
     public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar)
     AND EXISTS(
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL
         AND r.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
     )
     AND public.fn_crm_puede_consultar_operacion_anulacion_v1(
       p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)
     )
   )
   OR
   (
     public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_legal'::varchar)
     AND EXISTS(
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL
         AND r.activo AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_legal'::varchar),false)
     )
     AND NOT EXISTS(
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL
         AND r.activo AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
     )
     AND p_actor IS DISTINCT FROM s.id_usuario_solicitante
     AND s.estado='PENDIENTE_LEGAL'
     AND public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva))
   )
   OR (s.estado IN ('APROBADA','EJECUTADA') AND (public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_legal'::varchar) OR public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar)) AND public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)))
 )
 FROM public.crm_solicitudes_anulacion s
 WHERE s.id_solicitud=p_solicitud
   AND ((s.tipo_operacion='VENTA' AND s.requiere_revision_legal) OR s.requiere_revision_financiera OR s.estado IN ('SOLICITADA','EN_REVISION','APROBADA','EJECUTADA') OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion x WHERE x.id_solicitud=s.id_solicitud))
),false)
WHERE p_actor IS NOT NULL AND p_actor>0
  AND coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'annulments.view'::varchar),false)
  AND p_solicitud IS NOT NULL AND p_solicitud>0;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_registrar_evidencia_legal_v1(p_actor bigint, p_solicitud bigint, p_tipo_documento character varying, p_clave_archivo character varying, p_nombre_original character varying, p_hash_sha256 character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_autorizacion jsonb;
 v_id_storage uuid;
 v_mime text;
 v_tamano bigint;
 v_actualizado timestamptz;
 v_registro public.crm_anulaciones_evidencias_legales%ROWTYPE;
 v_id_evidencia bigint;
 v_id_venta bigint;
 v_id_reserva bigint;
 v_tipo_operacion varchar;
 v_id_contrato bigint;
 v_tipo varchar := upper(btrim(coalesce(p_tipo_documento,'')));
BEGIN
 IF v_tipo NOT IN ('INFORME_LEGAL','ACUERDO_RESOLUCION','CARTA_NOTARIAL','OTRO_SUSTENTO','SUSTENTO_CIERRE','COMPROBANTE_DEVOLUCION') THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Tipo de documento legal invalido.';
 END IF;
 IF p_nombre_original IS NULL
    OR length(btrim(p_nombre_original)) NOT BETWEEN 5 AND 240
    OR p_nombre_original !~* '\.(pdf|jpe?g|png|webp)$'
    OR p_nombre_original ~ '[/\\[:cntrl:]]' THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Nombre de archivo inválido.';
 END IF;
 IF p_hash_sha256 IS NULL OR p_hash_sha256 !~ '^[a-fA-F0-9]{64}$' THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|El backend debe calcular SHA-256 del documento.';
 END IF;

 v_autorizacion := public.sp_crm_autorizar_carga_evidencia_legal_v1(
    p_actor,p_solicitud);
 IF v_tipo IN ('SUSTENTO_CIERRE','COMPROBANTE_DEVOLUCION') AND NOT EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.id_solicitud=p_solicitud AND s.estado IN ('SOLICITADA','EN_REVISION','PENDIENTE_LEGAL','APROBADA','EJECUTADA')) THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La evidencia de cierre corresponde a la regularización.'; END IF;

 IF p_clave_archivo IS NULL
    OR p_clave_archivo !~ (
      '^expedientes/'||p_solicitud::text||
      '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpe?g|png|webp)$'
    ) THEN
    RAISE EXCEPTION 'ARCHIVO_INVALIDO|Ruta del documento ajena a la solicitud.';
 END IF;

 -- Serializar registros y cambios de estado del expediente.
 SELECT id_venta,id_reserva,tipo_operacion INTO v_id_venta,v_id_reserva,v_tipo_operacion
 FROM public.crm_solicitudes_anulacion
 WHERE id_solicitud=p_solicitud FOR UPDATE;

 v_autorizacion := public.sp_crm_autorizar_carga_evidencia_legal_v1(
    p_actor,p_solicitud);

 IF v_tipo='COMPROBANTE_DEVOLUCION' AND NOT EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s JOIN public.crm_anulaciones_liquidaciones l USING(id_solicitud) LEFT JOIN public.crm_anulaciones_regularizacion z USING(id_solicitud) WHERE s.id_solicitud=p_solicitud AND (s.estado IN ('EN_REVISION','APROBADA') OR (s.estado='EJECUTADA' AND s.categoria_motivo='PLAZO_VENCIDO')) AND z.fecha_liquidacion IS NULL AND l.devolucion>0 AND sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(s.id_solicitud,public.fn_crm_resumen_financiero_anulacion_v1(s.tipo_operacion,coalesce(s.id_venta,s.id_reserva))) IS NOT NULL) THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|Se requiere propuesta vigente de devolución antes de registrar el comprobante real.'; END IF;
 SELECT o.id,(o.metadata->>'size')::bigint,
        o.metadata->>'mimetype',o.updated_at
 INTO v_id_storage,v_tamano,v_mime,v_actualizado
 FROM storage.objects o
 WHERE o.bucket_id='anulaciones-legales-private'
   AND o.name=p_clave_archivo;

 IF v_id_storage IS NULL THEN
    RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Cargue primero el archivo en Storage privado.';
 END IF;
 IF v_tamano IS NULL OR v_tamano NOT BETWEEN 1 AND 10485760
    OR v_mime IS NULL OR v_mime NOT IN ('application/pdf','image/jpeg','image/png','image/webp')
    OR sgi_finanzas_privado.fn_anulacion_mime_ruta_v1(p_clave_archivo) IS DISTINCT FROM v_mime
    OR sgi_finanzas_privado.fn_anulacion_mime_ruta_v1(p_nombre_original) IS DISTINCT FROM v_mime
    OR v_actualizado IS NULL THEN
    RAISE EXCEPTION 'ARCHIVO_INVALIDO|Formato o tamaño del documento no permitido.';
 END IF;

 SELECT * INTO v_registro
 FROM public.crm_anulaciones_evidencias_legales
 WHERE clave_archivo=p_clave_archivo;

 IF FOUND THEN
    IF NOT (v_registro.detalles ? 'eliminacionPendiente') AND v_registro.id_solicitud=p_solicitud
       AND v_registro.tipo_documento=v_tipo
       AND v_registro.nombre_original=btrim(p_nombre_original)
       AND v_registro.hash_sha256=btrim(lower(p_hash_sha256))
       AND v_registro.storage_object_id=v_id_storage
       AND v_registro.storage_updated_at=v_actualizado
       AND v_registro.tamano_bytes=v_tamano THEN
       RETURN jsonb_build_object(
         'success',true,'estado','YA_REGISTRADO',
         'idEvidencia',v_registro.id_evidencia,'idSolicitud',p_solicitud
       );
    END IF;
    RAISE EXCEPTION 'ARCHIVO_DUPLICADO|La ruta ya tiene otro registro inmutable.';
 END IF;

 INSERT INTO public.crm_anulaciones_evidencias_legales(
   id_solicitud,tipo_documento,bucket,clave_archivo,
   nombre_original,mime,tamano_bytes,hash_sha256,
   storage_object_id,storage_updated_at,id_usuario_registro
 ) VALUES (
   p_solicitud,v_tipo,'anulaciones-legales-private',p_clave_archivo,
   btrim(p_nombre_original),v_mime,v_tamano,lower(p_hash_sha256),
   v_id_storage,v_actualizado,p_actor
 ) RETURNING id_evidencia INTO v_id_evidencia;

 SELECT id_contrato INTO v_id_contrato
 FROM public.ven_contratos
 WHERE id_venta=v_id_venta
 ORDER BY id_contrato DESC LIMIT 1;

 INSERT INTO public.crm_anulaciones_historial(
   id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,evento,origen,
   id_usuario_actor,motivo,detalles
 ) VALUES (
   p_solicitud,v_tipo_operacion,v_id_reserva,v_id_venta,v_id_contrato,
   'EVIDENCIA_LEGAL_REGISTRADA','USUARIO',p_actor,
   'Registro de documento para evaluacion de anulacion',
   jsonb_build_object('idEvidencia',v_id_evidencia,
     'tipoDocumento',v_tipo,'tamanoBytes',v_tamano,
     'ejecucionRealizada',false)
 );

 RETURN jsonb_build_object(
   'success',true,'estado','REGISTRADO',
   'idEvidencia',v_id_evidencia,'idSolicitud',p_solicitud,
   'tipoDocumento',v_tipo,'tamanoBytes',v_tamano,
   'estadoValidacion','PENDIENTE_REVISION_LEGAL',
   'mensaje','Documento almacenado y registrado; aun no constituye dictamen favorable.'
 );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_cuentas_egreso_anulacion_v1(p_actor bigint, p_solicitud bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; moneda text;
BEGIN
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false) AND NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.reject'::varchar),false))) OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|No tiene alcance para esta liquidación.'; END IF;
 SELECT l.moneda INTO moneda FROM public.crm_anulaciones_liquidaciones l WHERE l.id_solicitud=p_solicitud;
 RETURN jsonb_build_object('cuentas',coalesce((SELECT jsonb_agg(jsonb_build_object('idCuenta',c.id_cuenta_financiera,'nombre',c.nombre,'moneda',m.codigo,'terminaEn',right(coalesce(c.numero_cuenta,''),4)) ORDER BY c.nombre) FROM public.fin_cuentas_financieras c JOIN public.cfg_monedas m USING(id_moneda) WHERE c.activo AND c.permite_egresos AND c.fecha_cierre IS NULL AND m.codigo=moneda AND c.codigo NOT ILIKE 'DEMO-%'),'[]'::jsonb));
END $function$;

CREATE OR REPLACE FUNCTION public.sp_crm_listar_solicitudes_anulacion_v2(p_actor bigint, p_tipo character varying DEFAULT NULL::character varying, p_estado character varying DEFAULT NULL::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_proyecto text DEFAULT NULL::text, p_origen character varying DEFAULT NULL::character varying, p_categoria character varying DEFAULT NULL::character varying, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_tipo text := upper(btrim(coalesce(p_tipo,'')));
  v_estado text := upper(btrim(coalesce(p_estado,'')));
  v_busqueda text := btrim(coalesce(p_busqueda,''));
  v_resultado jsonb;
BEGIN
  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,'annulments.view'::varchar),false) THEN
    RAISE EXCEPTION 'DENEGADO|No tiene permiso para ver Anulaciones.';
  END IF;

  IF v_tipo NOT IN ('','VENTA','SEPARACION')
    OR v_estado NOT IN (
       '','SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS',
       'PENDIENTE_LEGAL','APROBADA','RECHAZADA',
       'EJECUTADA','CANCELADA','REGULARIZACION')
    OR length(v_busqueda)>120
    OR length(coalesce(p_proyecto,''))>150
    OR coalesce(p_origen,'') NOT IN ('','USUARIO','SISTEMA')
    OR coalesce(p_categoria,'') NOT IN ('','DESISTIMIENTO_CLIENTE','MUTUO_ACUERDO','ERROR_COMERCIAL','INCUMPLIMIENTO','OTRO','PLAZO_VENCIDO','MORA_TRES_CUOTAS')
    OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros o paginacion invalidos.';
  END IF;

  WITH accesibles AS (
    SELECT s.id_solicitud,s.tipo_operacion,s.id_reserva,s.id_venta,
       s.categoria_motivo,s.motivo,s.estado,s.requiere_revision_financiera,
       s.requiere_revision_legal,s.id_usuario_solicitante,
       s.id_usuario_decision,s.id_usuario_ejecucion,s.justificacion_decision,
       s.fecha_solicitud,s.fecha_decision,s.fecha_ejecucion,s.version,
       coalesce(v.codigo,r.codigo) AS codigo_operacion,
       l.codigo AS codigo_lote,pr.nombre AS proyecto,
       coalesce(tit.comprador,trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno))) AS comprador,
       s.evidencias AS evidencias
    FROM public.crm_solicitudes_anulacion s
    LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
    LEFT JOIN public.ven_reservas r ON r.id_reserva=s.id_reserva
    LEFT JOIN public.inm_lotes l ON l.id_lote=coalesce(v.id_lote,r.id_lote)
    LEFT JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
    LEFT JOIN public.core_personas per ON per.id_persona=r.id_persona
    LEFT JOIN LATERAL (SELECT trim(concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) comprador FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) JOIN public.core_personas p ON p.id_persona=cl.id_persona WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_cliente LIMIT 1) tit ON true
    WHERE public.fn_crm_puede_consultar_operacion_anulacion_v1(
       p_actor,s.tipo_operacion,
       CASE WHEN s.tipo_operacion='VENTA' THEN s.id_venta ELSE s.id_reserva END
    )
  ), filtradas AS (
    SELECT a.* FROM accesibles a
    WHERE (v_tipo='' OR a.tipo_operacion=v_tipo)
      AND (v_estado='' OR a.estado=v_estado OR (v_estado='EN_REVISION' AND a.estado='APROBADA') OR (v_estado='REGULARIZACION' AND (a.estado IN ('EN_REVISION','APROBADA') OR (a.estado='SOLICITADA' AND NOT a.requiere_revision_financiera AND NOT a.requiere_revision_legal) OR (a.estado='EJECUTADA' AND (a.categoria_motivo='PLAZO_VENCIDO' AND a.requiere_revision_financiera OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion z WHERE z.id_solicitud=a.id_solicitud))))))
      AND (coalesce(p_proyecto,'')='' OR a.proyecto=p_proyecto)
      AND (coalesce(p_origen,'')='' OR (p_origen='SISTEMA' AND a.id_usuario_solicitante IS NULL) OR (p_origen='USUARIO' AND a.id_usuario_solicitante IS NOT NULL))
      AND (coalesce(p_categoria,'')='' OR a.categoria_motivo=p_categoria)
      AND (p_desde IS NULL OR (a.fecha_solicitud AT TIME ZONE 'America/Lima')::date>=p_desde)
      AND (p_hasta IS NULL OR (a.fecha_solicitud AT TIME ZONE 'America/Lima')::date<=p_hasta)
      AND (
        v_busqueda=''
        OR a.codigo_operacion ILIKE '%'||v_busqueda||'%'
        OR a.codigo_lote ILIKE '%'||v_busqueda||'%'
        OR a.comprador ILIKE '%'||v_busqueda||'%'
        OR a.proyecto ILIKE '%'||v_busqueda||'%'
        OR a.motivo ILIKE '%'||v_busqueda||'%'
        OR a.id_solicitud::text=v_busqueda
        OR ('ANU-'||lpad(a.id_solicitud::text,6,'0')) ILIKE '%'||v_busqueda||'%'
      )
  ), pagina AS (
    SELECT * FROM filtradas
    ORDER BY fecha_solicitud DESC,id_solicitud DESC
    LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
  )
  SELECT jsonb_build_object(
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idSolicitud',x.id_solicitud,
        'tipoOperacion',x.tipo_operacion,
        'idOperacion',coalesce(x.id_venta,x.id_reserva),
        'codigoOperacion',x.codigo_operacion,
        'codigoLote',x.codigo_lote,'comprador',nullif(x.comprador,''),'proyecto',x.proyecto,
        'origen',CASE WHEN x.id_usuario_solicitante IS NULL THEN 'SISTEMA' ELSE 'USUARIO' END,
        'mora',CASE WHEN x.categoria_motivo='MORA_TRES_CUOTAS' THEN x.evidencias->0 ELSE NULL END,
        'resumenFinanciero',public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva))-'huella',
        'liquidacion',(SELECT jsonb_build_object('recibido',l.recibido,'devolucion',l.devolucion,'retencion',l.retencion,'moneda',l.moneda,'sustento',l.sustento,'fecha',l.fecha,'estado','PROPUESTA','vigente',l.huella=public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva))->>'huella') FROM public.crm_anulaciones_liquidaciones l WHERE l.id_solicitud=x.id_solicitud),
        'regularizacion',(SELECT jsonb_build_object('legal',z.fecha_legal IS NOT NULL,'autorizada',z.fecha_autorizacion IS NOT NULL,'liquidada',z.fecha_liquidacion IS NOT NULL,'cerrada',z.fecha_cierre IS NOT NULL,'mecanismo',z.mecanismo,'liberarLote',z.liberar_lote,'fechaLegal',z.fecha_legal,'fechaAutorizacion',z.fecha_autorizacion,'fechaLiquidacion',z.fecha_liquidacion,'fechaCierre',z.fecha_cierre,'codigoEgreso',f.codigo,'vigente',z.huella_propuesta=sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(x.id_solicitud,public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva)))) FROM public.crm_anulaciones_regularizacion z LEFT JOIN public.fin_movimientos f USING(id_movimiento) WHERE z.id_solicitud=x.id_solicitud),
        'categoriaMotivo',x.categoria_motivo,
        'motivo',x.motivo,
        'estado',x.estado,
        'requiereRevisionFinanciera',x.requiere_revision_financiera,
        'requiereRevisionLegal',x.requiere_revision_legal,
        'idUsuarioSolicitante',x.id_usuario_solicitante,
        'idUsuarioDecision',x.id_usuario_decision,
        'idUsuarioEjecucion',x.id_usuario_ejecucion,
        'justificacionDecision',x.justificacion_decision,
        'fechaSolicitud',x.fecha_solicitud,
        'fechaDecision',x.fecha_decision,
        'fechaEjecucion',x.fecha_ejecucion,
        'version',x.version
      ) ORDER BY x.fecha_solicitud DESC,x.id_solicitud DESC)
      FROM pagina x
    ),'[]'::jsonb),
    'indicadores',(SELECT jsonb_build_object('abiertas',count(*) FILTER(WHERE estado IN ('SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS','PENDIENTE_LEGAL','APROBADA')),'finanzas',count(*) FILTER(WHERE estado='PENDIENTE_FINANZAS'),'legal',count(*) FILTER(WHERE estado='PENDIENTE_LEGAL'),'ejecutadas',count(*) FILTER(WHERE estado='EJECUTADA')) FROM accesibles),
    'proyectos',coalesce((SELECT jsonb_agg(pr.proyecto ORDER BY pr.proyecto) FROM (SELECT DISTINCT proyecto FROM accesibles WHERE proyecto IS NOT NULL) pr),'[]'::jsonb),
    'total',(SELECT count(*) FROM filtradas),
    'pagina',p_pagina,
    'tamano',p_tamano,
    'paginas',ceil((SELECT count(*) FROM filtradas)::numeric/p_tamano)::integer
  ) INTO v_resultado;

  RETURN v_resultado;
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_registrar_revision_legal_anulacion_v1(p_actor bigint, p_solicitud bigint, p_version_esperada integer, p_resultado character varying, p_sustento text, p_id_evidencia bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_resultado text := upper(btrim(coalesce(p_resultado,'')));
 v_sustento text := btrim(coalesce(p_sustento,''));
 v_s public.crm_solicitudes_anulacion%ROWTYPE;
 v_e public.crm_anulaciones_evidencias_legales%ROWTYPE;
 v_storage uuid;
 v_storage_updated timestamptz;
 v_mime text;
 v_tamano bigint;
 v_venta_estado text;
 v_contrato_estado text;
 v_id_contrato bigint;
 v_nuevo_estado text;
 v_id_revision bigint;
 v_finanzas_conforme boolean:=false;
 v_revision_financiera bigint;
 v_detalle jsonb:='{}'::jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0
   OR p_version_esperada IS NULL OR p_version_esperada<=0
   OR v_resultado NOT IN ('CONFORME','OBSERVADA','NO_PROCEDE')
   OR length(v_sustento) NOT BETWEEN 40 AND 2000
   OR (p_id_evidencia IS NOT NULL AND p_id_evidencia<=0) THEN
   RAISE EXCEPTION 'DATOS_INVALIDOS|Identificadores, resultado o sustento legal no validos.';
 END IF;

 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
   p_actor,'annulments.review_legal'::varchar),false)
   OR NOT EXISTS(
     SELECT 1 FROM public.seg_usuarios_roles ur
     JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
     WHERE ur.id_usuario=p_actor AND ur.activo
       AND ur.fecha_revocacion IS NULL AND rol.activo
       AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_legal'::varchar),false)
   )
   OR EXISTS(
     SELECT 1 FROM public.seg_usuarios_roles ur
     JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
     WHERE ur.id_usuario=p_actor AND ur.activo
       AND ur.fecha_revocacion IS NULL AND rol.activo
       AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
   ) THEN
   RAISE EXCEPTION 'DENEGADO|Se requiere permiso de revisión legal independiente de la decisión.';
 END IF;

 SELECT * INTO v_s FROM public.crm_solicitudes_anulacion
 WHERE id_solicitud=p_solicitud FOR UPDATE;

 IF NOT FOUND THEN
   RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe la solicitud.';
 END IF;
 IF v_s.version<>p_version_esperada THEN
   RAISE EXCEPTION 'VERSION_DESACTUALIZADA|El expediente cambio, vuelva a consultarlo.';
 END IF;
 IF v_s.tipo_operacion<>'VENTA' OR v_s.estado<>'PENDIENTE_LEGAL'
     OR NOT v_s.requiere_revision_legal THEN
   RAISE EXCEPTION 'TRANSICION_INVALIDA|La venta no esta en revision legal.';
 END IF;
 IF p_actor=v_s.id_usuario_solicitante THEN
   RAISE EXCEPTION 'DENEGADO|El solicitante no puede emitir su propio dictamen legal.';
 END IF;

 SELECT r.id_usuario_revisor INTO v_revision_financiera
 FROM public.crm_anulaciones_revisiones r
 WHERE r.id_solicitud=p_solicitud AND r.tipo_revision='FINANCIERA'
 ORDER BY r.fecha_revision DESC,r.id_revision DESC LIMIT 1;
 IF v_revision_financiera=p_actor THEN
   RAISE EXCEPTION 'DENEGADO|Las revisiones financiera y legal deben ser independientes.';
 END IF;

 SELECT ev.codigo INTO v_venta_estado
 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev
    ON ev.id_estado_venta=v.id_estado_venta
 WHERE v.id_venta=v_s.id_venta;

 SELECT c.id_contrato,ec.codigo
 INTO v_id_contrato,v_contrato_estado
 FROM public.ven_contratos c
 JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
 WHERE c.id_venta=v_s.id_venta
 ORDER BY c.id_contrato DESC LIMIT 1;

 IF p_id_evidencia IS NOT NULL THEN
   SELECT * INTO v_e FROM public.crm_anulaciones_evidencias_legales
   WHERE id_evidencia=p_id_evidencia AND id_solicitud=p_solicitud;
   IF NOT FOUND THEN
     RAISE EXCEPTION 'EVIDENCIA_NO_EXISTE|El PDF no pertenece a esta solicitud.';
   END IF;

   SELECT o.id,o.updated_at,o.metadata->>'mimetype',
     CASE WHEN (o.metadata->>'size') ~ '^[0-9]+$'
          THEN (o.metadata->>'size')::bigint ELSE NULL END
   INTO v_storage,v_storage_updated,v_mime,v_tamano
   FROM storage.objects o
   WHERE o.bucket_id=v_e.bucket AND o.name=v_e.clave_archivo;
 END IF;

 IF v_resultado='CONFORME' THEN
   IF p_id_evidencia IS NULL OR v_e.id_evidencia IS NULL THEN
     RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Se exige un informe o acuerdo legal registrado.';
   END IF;
   IF v_e.tipo_documento NOT IN ('SUSTENTO_CIERRE','ACUERDO_RESOLUCION') THEN
     RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Se requiere informe legal o acuerdo de resolucion.';
   END IF;
   IF v_storage IS DISTINCT FROM v_e.storage_object_id
       OR v_storage_updated IS DISTINCT FROM v_e.storage_updated_at
       OR v_mime IS DISTINCT FROM v_e.mime OR v_e.detalles ? 'eliminacionPendiente'
       OR v_tamano IS DISTINCT FROM v_e.tamano_bytes THEN
     RAISE EXCEPTION 'EVIDENCIA_ALTERADA|PDF legal ausente o cambiado desde su registro.';
   END IF;
   IF v_venta_estado NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA')
      OR v_contrato_estado IS NULL THEN
     RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|El contrato cambio de estado o no esta disponible.';
   END IF;
 END IF;

 SELECT EXISTS(
   SELECT 1 FROM public.crm_anulaciones_revisiones r
   WHERE r.id_revision=(
     SELECT max(r2.id_revision)
     FROM public.crm_anulaciones_revisiones r2
     WHERE r2.id_solicitud=p_solicitud AND r2.tipo_revision='FINANCIERA'
   ) AND r.resultado='CONFORME'
 ) INTO v_finanzas_conforme;

 v_nuevo_estado:=CASE
    WHEN v_resultado='CONFORME' AND v_s.requiere_revision_financiera
         AND NOT v_finanzas_conforme THEN 'PENDIENTE_FINANZAS'
    WHEN v_resultado='CONFORME' THEN 'EN_REVISION'
    WHEN v_resultado='NO_PROCEDE' THEN 'EN_REVISION'
    ELSE 'PENDIENTE_LEGAL'
 END;

 v_detalle:=jsonb_build_object(
   'resultado',v_resultado,
   'huellaPropuesta',sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,public.fn_crm_resumen_financiero_anulacion_v1('VENTA',v_s.id_venta)),
   'estadoVenta',v_venta_estado,
   'estadoContrato',v_contrato_estado,
   'idContrato',v_id_contrato,
   'idEvidencia',p_id_evidencia,
   'finanzasConformeAlRegistrar',v_finanzas_conforme,
   'archivoDisponible',
      coalesce(v_storage=v_e.storage_object_id
       AND v_storage_updated=v_e.storage_updated_at
       AND v_mime=v_e.mime AND NOT (v_e.detalles ? 'eliminacionPendiente')
       AND v_tamano=v_e.tamano_bytes,false)
 );
 IF p_id_evidencia IS NOT NULL THEN
   v_detalle:=v_detalle||jsonb_build_object(
     'sha256',btrim(v_e.hash_sha256),
     'storageObjectId',v_e.storage_object_id,
     'storageUpdatedAt',v_e.storage_updated_at
   );
 END IF;

 INSERT INTO public.crm_anulaciones_revisiones(
    id_solicitud,tipo_revision,resultado,sustento,
    referencia_evidencia,detalle_revision,version_solicitud,id_usuario_revisor
 ) VALUES(
    p_solicitud,'LEGAL',v_resultado,v_sustento,
    CASE WHEN p_id_evidencia IS NULL THEN NULL ELSE p_id_evidencia::varchar END,
    v_detalle,v_s.version,p_actor
 ) RETURNING id_revision INTO v_id_revision;

 UPDATE public.crm_solicitudes_anulacion
 SET estado=v_nuevo_estado,version=version+1,
     fecha_actualizacion=now()
 WHERE id_solicitud=p_solicitud AND version=p_version_esperada;

 IF NOT FOUND THEN
   RAISE EXCEPTION 'VERSION_DESACTUALIZADA|No se pudo guardar la revision.';
 END IF;

 INSERT INTO public.crm_anulaciones_historial(
  id_solicitud,tipo_operacion,id_venta,id_contrato,
  evento,origen,id_usuario_actor,motivo,
  estado_anterior_operacion,estado_nuevo_operacion,
  estados_antes,estados_despues,detalles
 ) VALUES(
  v_s.id_solicitud,'VENTA',v_s.id_venta,v_id_contrato,
  CASE v_resultado WHEN 'CONFORME' THEN 'REVISION_LEGAL_CONFORME'
    WHEN 'OBSERVADA' THEN 'REVISION_LEGAL_OBSERVADA'
    ELSE 'REVISION_LEGAL_NO_PROCEDE' END,
  'USUARIO',p_actor,v_sustento,
  v_venta_estado,v_venta_estado,
  jsonb_build_object('solicitud',v_s.estado,'version',v_s.version),
  jsonb_build_object('solicitud',v_nuevo_estado,'version',v_s.version+1),
  jsonb_build_object('idRevision',v_id_revision,
    'idEvidencia',p_id_evidencia,
    'resultado',v_resultado,'ejecucionRealizada',false)
 );

 RETURN jsonb_build_object(
   'success',true,'idSolicitud',p_solicitud,'idRevision',v_id_revision,
   'resultado',v_resultado,'estadoSolicitud',v_nuevo_estado,
   'version',v_s.version+1,'ejecucionRealizada',false,
   'mensaje','Dictamen legal registrado sin modificar la venta ni el contrato.'
 );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_solicitar_anulacion_v1(p_actor bigint, p_tipo character varying, p_id_operacion bigint, p_categoria character varying, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_tipo text := upper(btrim(coalesce(p_tipo,'')));
    v_categoria text := upper(btrim(coalesce(p_categoria,'')));
    v_motivo text := btrim(coalesce(p_motivo,''));
    v_lote bigint;
    v_persona bigint;
    v_reserva_venta bigint;
    v_estado text;
    v_codigo text;
    v_id_contrato bigint;
    v_estado_contrato text;
    v_tiene_aprobacion boolean := false;
    v_autorizado_global boolean := false;
    v_alcance boolean := false;
    v_financiera boolean := false;
    v_legal boolean := false;
    v_hay_pagos boolean := false;
    v_hay_vouchers boolean := false;
    v_hay_plan boolean := false;
    v_hay_cuotas boolean := false;
    v_solicitud bigint;
    v_id_reserva bigint;
    v_id_venta bigint;
BEGIN
    IF p_actor IS NULL OR p_actor<=0 OR p_id_operacion IS NULL OR p_id_operacion<=0
       OR v_tipo NOT IN ('SEPARACION','VENTA')
       OR v_categoria NOT IN ('DESISTIMIENTO_CLIENTE','MUTUO_ACUERDO',
                              'ERROR_COMERCIAL','INCUMPLIMIENTO','OTRO')
       OR length(v_motivo) NOT BETWEEN 20 AND 2000 THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Tipo, operacion, categoria o justificacion invalidos.';
    END IF;

    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.create'),false) THEN
        RAISE EXCEPTION 'DENEGADO|No tiene permiso para crear solicitudes de Anulaciones.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM public.seg_usuarios_roles ur
        JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
        WHERE ur.id_usuario=p_actor AND ur.activo
          AND ur.fecha_revocacion IS NULL AND rol.activo
          AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.create'::varchar),false)
    ) THEN
        RAISE EXCEPTION 'DENEGADO|Este rol no puede registrar solicitudes comerciales.';
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.seg_usuarios_roles ur
        JOIN public.seg_roles rol ON rol.id_rol=ur.id_rol
        WHERE ur.id_usuario=p_actor AND ur.activo
          AND ur.fecha_revocacion IS NULL AND rol.activo
          AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.request_global'::varchar),false)
    ) INTO v_autorizado_global;

    -- Bloqueo consistente: lote -> reserva/venta.
    IF v_tipo='SEPARACION' THEN
        SELECT id_lote INTO v_lote
        FROM public.ven_reservas WHERE id_reserva=p_id_operacion;
    ELSE
        SELECT id_lote INTO v_lote
        FROM public.ven_ventas WHERE id_venta=p_id_operacion;
    END IF;

    IF v_lote IS NULL THEN
        RAISE EXCEPTION 'OPERACION_NO_EXISTE|No se encontro la operacion.';
    END IF;

    PERFORM 1 FROM public.inm_lotes WHERE id_lote=v_lote FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'LOTE_NO_EXISTE|No se encontro el lote relacionado.';
    END IF;

    IF v_tipo='SEPARACION' THEN
        SELECT r.codigo, er.codigo,r.id_persona
        INTO v_codigo,v_estado,v_persona
        FROM public.ven_reservas r
        JOIN public.cfg_estados_reserva er ON er.id_estado_reserva=r.id_estado_reserva
        WHERE r.id_reserva=p_id_operacion AND r.id_lote=v_lote
        FOR UPDATE OF r;

        IF v_estado NOT IN ('PENDIENTE','VIGENTE') THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separacion no se encuentra activa.';
        END IF;

        SELECT v_autorizado_global OR EXISTS (
            SELECT 1 FROM public.ven_reservas r
            WHERE r.id_reserva=p_id_operacion AND r.id_usuario_registro=p_actor
        ) OR EXISTS (
            SELECT 1 FROM public.crm_prospectos pro
            JOIN public.crm_prospectos_intereses i
              ON i.id_prospecto=pro.id_prospecto
             AND i.id_proyecto=(SELECT id_proyecto FROM public.inm_lotes WHERE id_lote=v_lote)
             AND i.activo
            WHERE pro.id_persona=v_persona
              AND public.fn_crm_puede_consultar_prospecto(p_actor,pro.id_prospecto)
        ) INTO v_alcance;

        IF EXISTS (
            SELECT 1 FROM public.ven_ventas v
            JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
            WHERE v.id_reserva=p_id_operacion AND ev.codigo<>'ANULADA'
        ) THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La separacion tiene venta asociada; tramitar la venta.';
        END IF;

        v_id_reserva:=p_id_operacion;
    ELSE
        SELECT v.codigo,ev.codigo,v.id_reserva
        INTO v_codigo,v_estado,v_reserva_venta
        FROM public.ven_ventas v
        JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
        WHERE v.id_venta=p_id_operacion AND v.id_lote=v_lote
        FOR UPDATE OF v;

        IF v_estado NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA') THEN
            RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|El estado de la venta no permite solicitar anulacion.';
        END IF;

        SELECT v_autorizado_global OR EXISTS (
            SELECT 1 FROM public.ven_ventas v
            WHERE v.id_venta=p_id_operacion AND v.id_usuario_registro=p_actor
        ) OR EXISTS (
            SELECT 1
            FROM public.com_ventas_asesores va
            JOIN public.com_asesores a ON a.id_asesor=va.id_asesor
            JOIN public.seg_usuarios u ON u.id_persona=a.id_persona
            WHERE va.id_venta=p_id_operacion AND u.id_usuario=p_actor
        ) INTO v_alcance;

        SELECT c.id_contrato,ec.codigo
        INTO v_id_contrato,v_estado_contrato
        FROM public.ven_contratos c
        JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
        WHERE c.id_venta=p_id_operacion
        ORDER BY c.id_contrato DESC LIMIT 1;

        SELECT EXISTS (
            SELECT 1 FROM public.ven_contratos_aprobaciones ap
            JOIN public.ven_contratos c ON c.id_contrato=ap.id_contrato
            WHERE c.id_venta=p_id_operacion AND ap.firma_revisada=true
        ) INTO v_tiene_aprobacion;

        v_legal:=(v_estado='CONTRATADA'
                  OR v_estado_contrato IN ('VIGENTE','RESUELTO','FINALIZADO')
                  OR v_tiene_aprobacion);
        v_id_venta:=p_id_operacion;
    END IF;

    IF NOT coalesce(v_alcance,false) THEN
        RAISE EXCEPTION 'DENEGADO|Sin acceso a la operacion comercial indicada.';
    END IF;

    IF EXISTS (
        SELECT 1 FROM public.crm_solicitudes_anulacion s
        WHERE s.tipo_operacion=v_tipo
          AND (s.id_reserva=v_id_reserva OR s.id_venta=v_id_venta)
          AND s.estado NOT IN ('RECHAZADA','EJECUTADA','CANCELADA')
    ) THEN
        RAISE EXCEPTION 'SOLICITUD_DUPLICADA|Ya existe una solicitud de anulacion abierta.';
    END IF;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_pagos p
        JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
        WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND ((v_id_reserva IS NOT NULL AND p.id_reserva=v_id_reserva)
           OR (v_id_venta IS NOT NULL AND
              (p.id_venta=v_id_venta OR
                (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta))))) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_id_reserva,v_reserva_venta)))
          AND ep.codigo<>'ANULADO'
    ) INTO v_hay_pagos;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_vouchers vo
        JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
        JOIN public.pag_pagos p ON p.id_pago=vo.id_pago
        WHERE ((NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND ((v_id_reserva IS NOT NULL AND p.id_reserva=v_id_reserva)
           OR (v_id_venta IS NOT NULL AND
              (p.id_venta=v_id_venta OR
                (v_reserva_venta IS NOT NULL AND p.id_reserva=v_reserva_venta))))) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=coalesce(v_id_reserva,v_reserva_venta)))
          AND ev.codigo<>'RECHAZADO'
    ) INTO v_hay_vouchers;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_planes_pago pp
        WHERE v_id_venta IS NOT NULL AND pp.id_venta=v_id_venta
    ) INTO v_hay_plan;

    SELECT EXISTS (
        SELECT 1 FROM public.pag_cuotas cu
        JOIN public.pag_planes_pago pp ON pp.id_plan_pago=cu.id_plan_pago
        WHERE v_id_venta IS NOT NULL AND pp.id_venta=v_id_venta
    ) INTO v_hay_cuotas;

    v_financiera:=v_hay_pagos OR v_hay_vouchers OR v_hay_plan OR v_hay_cuotas OR (v_tipo='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_id_venta AND monto_pendiente_revision>0)) OR (v_tipo='VENTA' AND EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE id_venta=v_id_venta));

    v_legal:=v_legal OR (v_tipo='VENTA' AND v_financiera);
    v_financiera:=v_financiera OR v_legal;
    INSERT INTO public.crm_solicitudes_anulacion (
      tipo_operacion,id_reserva,id_venta,categoria_motivo,motivo,
      estado,requiere_revision_financiera,requiere_revision_legal,
      id_usuario_solicitante
    ) VALUES (
      v_tipo,v_id_reserva,v_id_venta,v_categoria,v_motivo,
      'SOLICITADA',v_financiera,v_legal,p_actor
    ) RETURNING id_solicitud INTO v_solicitud;

    INSERT INTO public.crm_anulaciones_historial (
      id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,
      evento,origen,id_usuario_actor,motivo,
      estado_anterior_operacion,estado_nuevo_operacion,
      estados_antes,estados_despues,impacto_financiero,detalles
    ) VALUES (
      v_solicitud,v_tipo,v_id_reserva,v_id_venta,v_id_contrato,
      'SOLICITUD_REGISTRADA','USUARIO',p_actor,v_motivo,
      v_estado,v_estado,
      jsonb_build_object('operacion',v_estado,'contrato',v_estado_contrato),
      jsonb_build_object('operacion',v_estado,'solicitud','SOLICITADA'),
      jsonb_build_object('requiereRevision',v_financiera,
                         'pagos',v_hay_pagos,'vouchers',v_hay_vouchers,
                         'planes',v_hay_plan,'cuotas',v_hay_cuotas),
      jsonb_build_object('categoria',v_categoria,'idLote',v_lote,
                         'codigoOperacion',v_codigo,'requiereRevisionLegal',v_legal)
    );

    IF v_financiera OR v_legal THEN
      UPDATE public.crm_solicitudes_anulacion SET estado=CASE WHEN v_financiera THEN 'PENDIENTE_FINANZAS' ELSE 'PENDIENTE_LEGAL' END,version=version+1,fecha_actualizacion=now() WHERE id_solicitud=v_solicitud;
      INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,evento,origen,motivo,estado_anterior_operacion,estado_nuevo_operacion,estados_antes,estados_despues,detalles)
      VALUES(v_solicitud,v_tipo,v_id_reserva,v_id_venta,v_id_contrato,CASE WHEN v_financiera THEN 'DERIVADA_FINANZAS' ELSE 'DERIVADA_LEGAL' END,'SISTEMA','Clasificación automática según pagos, financiación y contrato.',v_estado,v_estado,jsonb_build_object('solicitud','SOLICITADA'),jsonb_build_object('solicitud',CASE WHEN v_financiera THEN 'PENDIENTE_FINANZAS' ELSE 'PENDIENTE_LEGAL' END),jsonb_build_object('requiereRevisionFinanciera',v_financiera,'requiereRevisionLegal',v_legal));
    END IF;
    RETURN jsonb_build_object(
      'success',true,'idSolicitud',v_solicitud,
      'tipoOperacion',v_tipo,'idOperacion',p_id_operacion,'codigoOperacion',v_codigo,
      'estadoSolicitud',CASE WHEN v_financiera THEN 'PENDIENTE_FINANZAS' WHEN v_legal THEN 'PENDIENTE_LEGAL' ELSE 'SOLICITADA' END,'estadoOperacion',v_estado,
      'requiereRevisionFinanciera',v_financiera,
      'requiereRevisionLegal',v_legal,
      'mensaje','Solicitud registrada para revision. La operacion no ha sido anulada.'
    );
END;
$function$;
CREATE FUNCTION public.sp_crm_finalizar_anulacion_v1(p_actor bigint,p_solicitud bigint,p_version integer,p_sustento text,p_evidencia_cierre bigint,p_evidencia_pago bigint,p_cuenta bigint,p_fecha date,p_referencia varchar,p_mecanismo varchar,p_liberar boolean,p_confirmar_egreso boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 s public.crm_solicitudes_anulacion%ROWTYPE; z public.crm_anulaciones_regularizacion%ROWTYPE; li public.crm_anulaciones_liquidaciones%ROWTYPE;
 v_venta public.ven_ventas%ROWTYPE; v_reserva public.ven_reservas%ROWTYPE; v_contrato public.ven_contratos%ROWTYPE; v_lote public.inm_lotes%ROWTYPE;
 v_aprobacion jsonb; v_revision public.crm_anulaciones_revisiones%ROWTYPE; v_cierre bigint; v_revisor bigint; p_evidencia bigint:=p_evidencia_pago; v_resumen jsonb; v_huella text; v_operacion text; v_motivo text:=btrim(coalesce(p_sustento,'')); v_ref text:=btrim(coalesce(p_referencia,'')); v_estado text; v_lote_estado text; v_destino integer; v_fecha date:=(now() AT TIME ZONE 'America/Lima')::date; v_egreso bigint; v_categoria bigint; v_confirmado integer; v_hash text; v_doc_actor bigint; v_evento text; v_es_caducidad boolean;
BEGIN
 IF p_actor IS NULL OR p_solicitud IS NULL OR p_version IS NULL OR length(v_motivo) NOT BETWEEN 40 AND 2000 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere Gerencia y sustento de cierre.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|Expediente fuera de alcance.'; END IF;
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
 IF s.estado NOT IN ('SOLICITADA','EN_REVISION','APROBADA') AND NOT v_es_caducidad THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|Se requiere expediente aprobado o caducidad automática.'; END IF;
 IF EXISTS(SELECT 1 FROM public.crm_anulaciones_evidencias_legales e WHERE e.id_solicitud=p_solicitud AND e.detalles ? 'eliminacionPendiente') THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Complete la eliminación pendiente de documentos antes de continuar.'; END IF;

 -- Revalidar aprobación en la misma transacción, incluso para expedientes anteriores.
 IF NOT v_es_caducidad THEN
   v_aprobacion:=sgi_finanzas_privado.fn_aprobar_anulacion_integral_v1(p_actor,p_solicitud,p_version,'APROBAR',v_motivo);
   SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 END IF;
 IF z.fecha_liquidacion IS NOT NULL THEN
   RETURN public.sp_crm_regularizar_anulacion_v1(p_actor,p_solicitud,s.version,'CERRAR',v_motivo);
 END IF;
 v_resumen:=public.fn_crm_resumen_financiero_anulacion_v1(s.tipo_operacion,coalesce(s.id_venta,s.id_reserva));
 IF NOT v_es_caducidad AND NOT s.requiere_revision_legal AND NOT EXISTS(SELECT 1 FROM public.crm_anulaciones_liquidaciones WHERE id_solicitud=p_solicitud) AND (v_resumen->>'pagosHistoricos')::bigint=0 AND (v_resumen->>'vouchersHistoricos')::bigint=0 AND (v_resumen->>'comprobantesVenta')::bigint=0 AND (v_resumen->>'importeDeclarado')::numeric=0 AND (v_resumen->>'cuotasHistoricas')::bigint=0 THEN
   IF NOT coalesce(p_liberar,false) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Confirme disponibilidad del lote para la cancelación simple.'; END IF;
   IF p_evidencia_pago IS NOT NULL OR p_cuenta IS NOT NULL OR p_fecha IS NOT NULL OR v_ref<>'' THEN RAISE EXCEPTION 'DATOS_INVALIDOS|No corresponde egreso.'; END IF;
   IF NOT coalesce(sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,p_evidencia_cierre,'SUSTENTO_CIERRE'),false) THEN RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Adjunte sustento de cierre comercial.'; END IF;
   INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_venta,id_reserva,evento,origen,id_usuario_actor,motivo,detalles)
   VALUES(p_solicitud,s.tipo_operacion,s.id_venta,s.id_reserva,'ANULACION_CIERRE_INTEGRAL','USUARIO',p_actor,v_motivo,jsonb_build_object('evidenciaCierre',p_evidencia_cierre,'sinAbonos',true));
   RETURN public.sp_crm_ejecutar_anulacion_sin_abonos_v1(p_actor,p_solicitud,s.version,v_motivo);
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

 IF li.id_revisor=p_actor THEN RAISE EXCEPTION 'DENEGADO|El dictamen financiero debe ser independiente.'; END IF;
 IF NOT v_es_caducidad AND s.tipo_operacion='SEPARACION' AND v_reserva.fecha_vencimiento<=now() THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La separación venció; corresponde regularizar la caducidad.'; END IF;
 IF s.tipo_operacion='VENTA' AND s.requiere_revision_legal THEN
   SELECT * INTO v_revision FROM public.crm_anulaciones_revisiones WHERE id_solicitud=p_solicitud AND tipo_revision='LEGAL' ORDER BY fecha_revision DESC,id_revision DESC LIMIT 1;
   IF v_revision.resultado IS DISTINCT FROM 'CONFORME' OR v_revision.referencia_evidencia IS NULL OR v_revision.id_usuario_revisor=p_actor OR v_revision.id_usuario_revisor=li.id_revisor THEN RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|Se requiere dictamen jurídico independiente.'; END IF;
   IF z.id_solicitud IS NOT NULL AND z.huella_propuesta=v_huella AND z.huella_operacion=v_operacion AND sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,z.id_evidencia_legal,'SUSTENTO_CIERRE') AND z.id_revisor_legal=v_revision.id_usuario_revisor THEN
     v_cierre:=z.id_evidencia_legal;
   ELSE
     v_cierre:=v_revision.referencia_evidencia::bigint;
     IF NOT (sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,v_cierre,'SUSTENTO_CIERRE') OR sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,v_cierre,'ACUERDO_RESOLUCION')) THEN RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|Legal debe acreditar la resolución efectiva con sustento de cierre o acuerdo.'; END IF;
   END IF;
   v_revisor:=v_revision.id_usuario_revisor;
 ELSE
   v_cierre:=coalesce(p_evidencia_cierre,z.id_evidencia_legal);v_revisor:=p_actor;
   IF NOT coalesce(sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,v_cierre,'SUSTENTO_CIERRE'),false) THEN RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Adjunte sustento de cierre comercial.'; END IF;
 END IF;
 IF p_mecanismo IS NULL OR p_mecanismo NOT IN ('MUTUO_DISENSO','RESOLUCION_JUDICIAL','REQUERIMIENTO_NOTARIAL','CLAUSULA_RESOLUTORIA','CANCELACION_COMERCIAL','CADUCIDAD_SEPARACION') OR (v_es_caducidad AND p_mecanismo<>'CADUCIDAD_SEPARACION') OR (NOT v_es_caducidad AND p_mecanismo='CADUCIDAD_SEPARACION') OR (s.tipo_operacion='SEPARACION' AND NOT v_es_caducidad AND p_mecanismo<>'CANCELACION_COMERCIAL') OR (s.tipo_operacion='VENTA' AND s.requiere_revision_legal AND (v_contrato.fecha_firma IS NOT NULL OR v_estado='CONTRATADA' OR EXISTS(SELECT 1 FROM public.cfg_estados_contrato WHERE id_estado_contrato=v_contrato.id_estado_contrato AND codigo IN ('VIGENTE','FINALIZADO'))) AND p_mecanismo='CANCELACION_COMERCIAL') THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Mecanismo de cierre incompatible.'; END IF;
 IF z.fecha_autorizacion IS NOT NULL AND (z.huella_propuesta IS DISTINCT FROM v_huella OR z.huella_operacion IS DISTINCT FROM v_operacion) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|La autorización anterior cambió; devuelva a revisión.'; END IF;
 INSERT INTO public.crm_anulaciones_regularizacion(id_solicitud,huella_propuesta,huella_operacion,mecanismo,liberar_lote,id_evidencia_legal,id_revisor_legal,id_autorizador,fecha_autorizacion)
 VALUES(p_solicitud,v_huella,v_operacion,p_mecanismo,coalesce(p_liberar,false) AND NOT v_es_caducidad,v_cierre,v_revisor,p_actor,now())
 ON CONFLICT(id_solicitud) DO UPDATE SET huella_propuesta=excluded.huella_propuesta,huella_operacion=excluded.huella_operacion,mecanismo=excluded.mecanismo,liberar_lote=excluded.liberar_lote,id_evidencia_legal=excluded.id_evidencia_legal,id_revisor_legal=excluded.id_revisor_legal,id_autorizador=excluded.id_autorizador,fecha_autorizacion=coalesce(crm_anulaciones_regularizacion.fecha_autorizacion,excluded.fecha_autorizacion);
 SELECT * INTO z FROM public.crm_anulaciones_regularizacion WHERE id_solicitud=p_solicitud;
 IF li.devolucion>0 THEN
   IF NOT coalesce(p_confirmar_egreso,false) OR NOT coalesce(sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,p_evidencia,'COMPROBANTE_DEVOLUCION'),false) OR p_cuenta IS NULL OR p_fecha IS NULL OR p_fecha>v_fecha OR length(v_ref) NOT BETWEEN 3 AND 100 THEN RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Confirme el reembolso real con comprobante, cuenta, fecha y referencia.'; END IF;
   SELECT e.hash_sha256,e.id_usuario_registro INTO v_hash,v_doc_actor FROM public.crm_anulaciones_evidencias_legales e WHERE e.id_evidencia=p_evidencia;
    PERFORM 1 FROM public.fin_cuentas_financieras c JOIN public.cfg_monedas m USING(id_moneda) WHERE c.id_cuenta_financiera=p_cuenta AND c.activo AND c.permite_egresos AND c.fecha_cierre IS NULL AND m.codigo=li.moneda AND c.codigo NOT ILIKE 'DEMO-%' FOR UPDATE OF c;
    IF NOT FOUND THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta de egreso no habilitada o moneda incorrecta.'; END IF;
    IF EXISTS(SELECT 1 FROM public.fin_movimientos m WHERE m.id_cuenta_financiera=p_cuenta AND lower(btrim(m.numero_operacion))=lower(v_ref)) OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion WHERE hash_pago=v_hash) THEN RAISE EXCEPTION 'OPERACION_DUPLICADA|La referencia o comprobante ya fue utilizado.'; END IF;
    SELECT c.id_categoria INTO STRICT v_categoria FROM public.fin_categorias c JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE c.codigo='DEVOLUCION_ANULACION' AND c.activo AND t.codigo='EGRESO';
    SELECT id_estado_movimiento_financiero INTO STRICT v_confirmado FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
    INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
    VALUES(v_categoria,p_cuenta,v_confirmado,'DEV-ANU-'||p_solicitud,li.devolucion,p_fecha::timestamp AT TIME ZONE 'America/Lima',v_ref,'Devolución acreditada de expediente ANU-'||lpad(p_solicitud::text,6,'0'),left(v_motivo,500),v_doc_actor,p_actor,now()) RETURNING id_movimiento INTO v_egreso;
 ELSE
   IF p_evidencia IS NOT NULL OR p_cuenta IS NOT NULL OR p_fecha IS NOT NULL OR v_ref<>'' OR coalesce(p_confirmar_egreso,false) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Sin devolución no se registra egreso.'; END IF;
 END IF;
 -- Se registra al gerente que realmente verifica la devolución, sin atribuirla a Finanzas.
 UPDATE public.crm_anulaciones_regularizacion SET id_revisor_finanzas=p_actor,fecha_liquidacion=now(),id_evidencia_pago=p_evidencia,hash_pago=v_hash,id_movimiento=v_egreso WHERE id_solicitud=p_solicitud;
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

 UPDATE public.crm_solicitudes_anulacion SET version=version+1,fecha_actualizacion=now() WHERE id_solicitud=p_solicitud;
 INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_venta,id_reserva,evento,origen,id_usuario_actor,motivo,impacto_financiero,detalles)
 VALUES(p_solicitud,s.tipo_operacion,s.id_venta,s.id_reserva,'ANULACION_CIERRE_INTEGRAL','USUARIO',p_actor,v_motivo,v_resumen-'huella',jsonb_build_object('evidenciaCierre',v_cierre,'evidenciaPago',p_evidencia,'mecanismo',p_mecanismo,'liberarLote',p_liberar,'movimiento',v_egreso,'devolucion',li.devolucion,'retencion',li.retencion,'verificadoPorGerencia',true));
 RETURN jsonb_build_object('success',true,'idSolicitud',p_solicitud,'version',s.version+1,'estadoSolicitud','EJECUTADA','mensaje','Anulación ejecutada y liquidación registrada.');
END $function$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_aprobar_anulacion_integral_v1(bigint,bigint,integer,varchar,text) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION public.sp_crm_finalizar_anulacion_v1(bigint,bigint,integer,text,bigint,bigint,bigint,date,varchar,varchar,boolean,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_finalizar_anulacion_v1(bigint,bigint,integer,text,bigint,bigint,bigint,date,varchar,varchar,boolean,boolean) TO sigi_app_user,sgi_backend_user;
COMMIT;
