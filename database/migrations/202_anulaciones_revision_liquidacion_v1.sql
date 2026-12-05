-- 202: conformidad y aprobación de propuestas sin ejecutar dinero ni resolver contratos.
BEGIN;
CREATE FUNCTION sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud bigint,p_resumen jsonb) RETURNS text LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT md5(to_jsonb(l)::text) FROM public.crm_anulaciones_liquidaciones l
 WHERE l.id_solicitud=p_solicitud AND l.huella=p_resumen->>'huella'
 AND l.recibido=(p_resumen->>'importeConfirmado')::numeric
 AND l.recibido=(p_resumen->>'importeConciliado')::numeric
 AND l.moneda=p_resumen->>'moneda'
 AND (p_resumen->>'importeEnRevision')::numeric=0
 AND (p_resumen->>'declaracionesPendientes')::bigint=0
 AND (p_resumen->>'desglosesPendientes')::bigint=0
 AND coalesce(public.fn_usuario_tiene_permiso_seguridad(l.id_revisor,'annulments.review_finance'::varchar),false)
 AND NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(l.id_revisor,'annulments.approve'::varchar),false)
 AND NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(l.id_revisor,'annulments.reject'::varchar),false);
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(bigint,jsonb) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.sp_crm_registrar_revision_financiera_anulacion_v1(p_actor bigint, p_solicitud bigint, p_version_esperada integer, p_resultado character varying, p_sustento text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_resultado text := upper(btrim(coalesce(p_resultado,'')));
 v_sustento text := btrim(coalesce(p_sustento,''));
 v_s public.crm_solicitudes_anulacion%ROWTYPE;
 v_resumen jsonb;
 v_id_revision bigint;
 v_nuevo_estado text;
 v_id_contrato bigint;
 v_codigo_operacion text;
 v_estado_actual text;
BEGIN
 IF p_actor IS NULL OR p_actor<=0
    OR p_solicitud IS NULL OR p_solicitud<=0
    OR p_version_esperada IS NULL OR p_version_esperada<1
    OR v_resultado NOT IN ('CONFORME','OBSERVADA','NO_PROCEDE')
    OR length(v_sustento) NOT BETWEEN 40 AND 2000 THEN
   RAISE EXCEPTION 'DATOS_INVALIDOS|Revisor, solicitud, version, resultado y sustento son obligatorios.';
 END IF;

 -- El dictamen solo lo registra personal de Finanzas; no Gerencia.
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'annulments.review_finance'::varchar),false)
    OR NOT EXISTS (
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo
         AND ur.fecha_revocacion IS NULL AND r.activo
         AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.review_finance'::varchar),false)
    )
    OR EXISTS (
       SELECT 1 FROM public.seg_usuarios_roles ur
       JOIN public.seg_roles r ON r.id_rol=ur.id_rol
       WHERE ur.id_usuario=p_actor AND ur.activo
         AND ur.fecha_revocacion IS NULL AND r.activo
         AND (coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'annulments.reject'::varchar),false))
    )
 THEN
   RAISE EXCEPTION 'DENEGADO|Se requiere permiso de revisión financiera independiente de la decisión.';
 END IF;

 SELECT * INTO v_s
 FROM public.crm_solicitudes_anulacion
 WHERE id_solicitud=p_solicitud FOR UPDATE;

 IF NOT FOUND THEN
   RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No se encontro la solicitud.';
 END IF;

 IF v_s.version<>p_version_esperada THEN
   RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Recargue la solicitud antes de registrar el dictamen.';
 END IF;
 IF p_actor=v_s.id_usuario_solicitante OR EXISTS(SELECT 1 FROM public.crm_anulaciones_revisiones WHERE id_solicitud=p_solicitud AND tipo_revision='LEGAL' AND id_usuario_revisor=p_actor) THEN RAISE EXCEPTION 'DENEGADO|El dictamen financiero debe ser independiente.'; END IF;
 IF v_s.estado<>'PENDIENTE_FINANZAS' THEN
   RAISE EXCEPTION 'TRANSICION_INVALIDA|La solicitud no esta derivada a Finanzas.';
 END IF;

 IF NOT public.fn_crm_puede_consultar_operacion_anulacion_v1(
     p_actor,v_s.tipo_operacion,coalesce(v_s.id_venta,v_s.id_reserva)) THEN
    RAISE EXCEPTION 'DENEGADO|No tiene acceso a esta operacion comercial.';
 END IF;

 IF v_s.tipo_operacion='SEPARACION' THEN
   SELECT e.codigo,r.codigo
   INTO v_estado_actual,v_codigo_operacion
   FROM public.ven_reservas r
   JOIN public.cfg_estados_reserva e ON e.id_estado_reserva=r.id_estado_reserva
   WHERE r.id_reserva=v_s.id_reserva;
 ELSE
   SELECT e.codigo,v.codigo
   INTO v_estado_actual,v_codigo_operacion
   FROM public.ven_ventas v
   JOIN public.cfg_estados_venta e ON e.id_estado_venta=v.id_estado_venta
   WHERE v.id_venta=v_s.id_venta;

   SELECT id_contrato INTO v_id_contrato
   FROM public.ven_contratos WHERE id_venta=v_s.id_venta
   ORDER BY id_contrato DESC LIMIT 1;
 END IF;

 v_resumen:=public.fn_crm_resumen_financiero_anulacion_v1(
     v_s.tipo_operacion,coalesce(v_s.id_venta,v_s.id_reserva));

 IF v_resultado='CONFORME' THEN
   IF (v_s.tipo_operacion='SEPARACION'
          AND v_estado_actual NOT IN ('PENDIENTE','VIGENTE'))
       OR (v_s.tipo_operacion='VENTA'
          AND v_estado_actual NOT IN ('PENDIENTE','CONFIRMADA','CONTRATADA'))
       OR v_estado_actual IS NULL THEN
      RAISE EXCEPTION 'OPERACION_NO_SOLICITABLE|La operacion ya no admite anulacion.';
   END IF;

   -- El dictamen aprueba el plan de liquidación, no certifica la ejecución de un reembolso.
   IF (v_resumen->>'declaracionesPendientes')::bigint>0 OR (v_resumen->>'desglosesPendientes')::bigint>0 OR (v_resumen->>'importeEnRevision')::numeric>0 OR (v_resumen->>'importeConfirmado')::numeric IS DISTINCT FROM (v_resumen->>'importeConciliado')::numeric THEN
     RAISE EXCEPTION 'REVISION_OBLIGATORIA|Resuelva y concilie los cobros antes de emitir el dictamen.';
   END IF;
   IF (v_resumen->>'pagosHistoricos')::bigint>0 OR (v_resumen->>'vouchersHistoricos')::bigint>0 OR (v_resumen->>'comprobantesVenta')::bigint>0 OR (v_resumen->>'planesHistoricos')::bigint>0 THEN
     IF sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,v_resumen) IS NULL THEN
       RAISE EXCEPTION 'REVISION_OBLIGATORIA|Registre una propuesta de liquidación vigente, incluso si el saldo a liquidar es cero.';
     END IF;
   END IF;
   v_resumen:=v_resumen||jsonb_build_object('huellaPropuesta',sgi_finanzas_privado.fn_anulacion_propuesta_vigente_v1(p_solicitud,v_resumen),'alcanceDictamen','PROPUESTA_NO_EJECUTADA');

 END IF;

 v_nuevo_estado:=CASE
    WHEN v_resultado='CONFORME' AND (v_s.requiere_revision_legal OR (v_s.tipo_operacion='VENTA' AND ((v_resumen->>'pagosHistoricos')::bigint>0 OR (v_resumen->>'planesHistoricos')::bigint>0 OR (v_resumen->>'comprobantesVenta')::bigint>0)))
      THEN 'PENDIENTE_LEGAL'
    WHEN v_resultado='CONFORME' THEN 'EN_REVISION'
    ELSE 'PENDIENTE_FINANZAS'
 END;

 INSERT INTO public.crm_anulaciones_revisiones(
   id_solicitud,tipo_revision,resultado,sustento,
   version_solicitud,id_usuario_revisor,detalle_revision
 ) VALUES (
   p_solicitud,'FINANCIERA',v_resultado,v_sustento,
   v_s.version,p_actor,v_resumen
 ) RETURNING id_revision INTO v_id_revision;

 UPDATE public.crm_solicitudes_anulacion
 SET estado=v_nuevo_estado,requiere_revision_legal=requiere_revision_legal OR v_nuevo_estado='PENDIENTE_LEGAL',
     requiere_revision_financiera=true,
     version=version+1,
     fecha_actualizacion=now()
 WHERE id_solicitud=v_s.id_solicitud AND version=p_version_esperada;

 IF NOT FOUND THEN
   RAISE EXCEPTION 'VERSION_DESACTUALIZADA|La solicitud cambio durante el registro del dictamen.';
 END IF;

 INSERT INTO public.crm_anulaciones_historial(
   id_solicitud,tipo_operacion,id_reserva,id_venta,id_contrato,
   evento,origen,id_usuario_actor,motivo,
   estado_anterior_operacion,estado_nuevo_operacion,
   estados_antes,estados_despues,impacto_financiero,detalles
 ) VALUES (
   v_s.id_solicitud,v_s.tipo_operacion,v_s.id_reserva,v_s.id_venta,v_id_contrato,
   CASE v_resultado WHEN 'CONFORME' THEN 'REVISION_FINANCIERA_CONFORME'
                    WHEN 'OBSERVADA' THEN 'REVISION_FINANCIERA_OBSERVADA'
                    ELSE 'REVISION_FINANCIERA_NO_PROCEDE' END,
   'USUARIO',p_actor,v_sustento,v_estado_actual,v_estado_actual,
   jsonb_build_object('solicitud',v_s.estado,'version',v_s.version),
   jsonb_build_object('solicitud',v_nuevo_estado,'version',v_s.version+1),
   v_resumen,
   jsonb_build_object('idRevision',v_id_revision,
                      'resultado',v_resultado,
                      'codigoOperacion',v_codigo_operacion,
                      'ejecucionRealizada',false)
 );

 RETURN jsonb_build_object(
    'success',true,'idRevision',v_id_revision,'idSolicitud',p_solicitud,
    'resultado',v_resultado,'estadoSolicitud',v_nuevo_estado,
    'version',v_s.version+1,
    'ejecucionRealizada',false,
    'mensaje','Revision registrada para evaluacion de Gerencia; sin anular operaciones.'
 );
END;
$function$;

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
        IF p_actor=v_s.id_usuario_solicitante THEN RAISE EXCEPTION 'DENEGADO|El solicitante no puede aprobar su propia anulacion.'; END IF;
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
               v_legal_evidencia.tipo_documento NOT IN ('INFORME_LEGAL','ACUERDO_RESOLUCION')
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
               OR v_legal_storage_mime IS DISTINCT FROM 'application/pdf'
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
   IF v_e.tipo_documento NOT IN ('INFORME_LEGAL','ACUERDO_RESOLUCION') THEN
     RAISE EXCEPTION 'EVIDENCIA_REQUERIDA|Se requiere informe legal o acuerdo de resolucion.';
   END IF;
   IF v_storage IS DISTINCT FROM v_e.storage_object_id
       OR v_storage_updated IS DISTINCT FROM v_e.storage_updated_at
       OR v_mime IS DISTINCT FROM 'application/pdf'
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
       AND v_mime='application/pdf'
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

CREATE OR REPLACE FUNCTION public.sp_crm_proponer_liquidacion_anulacion_v1(p_actor bigint, p_solicitud bigint, p_version integer, p_devolucion numeric, p_retencion numeric, p_sustento text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; resumen jsonb; recibido numeric; moneda text; sustento text:=btrim(coalesce(p_sustento,'')); previo jsonb; propuesta jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0 OR p_version IS NULL OR p_version<=0 OR p_devolucion IS NULL OR p_retencion IS NULL OR p_devolucion<0 OR p_retencion<0 OR p_devolucion>99999999999999.99 OR p_retencion>99999999999999.99 OR p_devolucion<>round(p_devolucion,2) OR p_retencion<>round(p_retencion,2) OR length(sustento) NOT BETWEEN 40 AND 2000 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Indique montos válidos de devolución y retención y sustento de 40 a 2000 caracteres.'; END IF;
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.reject'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere revisión financiera independiente.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe el expediente.'; END IF;
 IF s.version<>p_version OR NOT (s.estado='PENDIENTE_FINANZAS' OR (s.estado='EJECUTADA' AND s.categoria_motivo='PLAZO_VENCIDO' AND s.requiere_revision_financiera)) THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|El expediente no está en revisión financiera vigente.'; END IF;
 IF p_actor=s.id_usuario_solicitante OR EXISTS(SELECT 1 FROM public.crm_anulaciones_revisiones WHERE id_solicitud=s.id_solicitud AND tipo_revision='LEGAL' AND id_usuario_revisor=p_actor) OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|El revisor no es independiente o no tiene alcance.'; END IF;
 resumen:=public.fn_crm_resumen_financiero_anulacion_v1(s.tipo_operacion,coalesce(s.id_venta,s.id_reserva));
 recibido:=(resumen->>'importeConfirmado')::numeric; moneda:=resumen->>'moneda';
 IF moneda IS NULL OR recibido<0 OR recibido IS DISTINCT FROM (resumen->>'importeConciliado')::numeric OR (resumen->>'importeEnRevision')::numeric>0 OR (resumen->>'declaracionesPendientes')::bigint>0 OR (resumen->>'desglosesPendientes')::bigint>0 THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Concilie primero todos los cobros y resuelva los comprobantes pendientes.'; END IF;
 IF p_devolucion+p_retencion<>recibido THEN RAISE EXCEPTION 'DATOS_INVALIDOS|La suma de devolución y retención debe coincidir con el dinero confirmado y conciliado.'; END IF;
 SELECT to_jsonb(l)-'huella' INTO previo FROM public.crm_anulaciones_liquidaciones l WHERE id_solicitud=s.id_solicitud;
 INSERT INTO public.crm_anulaciones_liquidaciones(id_solicitud,recibido,devolucion,retencion,moneda,sustento,huella,id_revisor,version_expediente)
 VALUES(s.id_solicitud,recibido,p_devolucion,p_retencion,moneda,sustento,resumen->>'huella',p_actor,s.version+1)
 ON CONFLICT(id_solicitud) DO UPDATE SET recibido=excluded.recibido,devolucion=excluded.devolucion,retencion=excluded.retencion,moneda=excluded.moneda,sustento=excluded.sustento,huella=excluded.huella,id_revisor=excluded.id_revisor,fecha=now(),version_expediente=excluded.version_expediente;
 propuesta:=jsonb_build_object('recibido',recibido,'devolucion',p_devolucion,'retencion',p_retencion,'moneda',moneda,'estado','PROPUESTA');
 UPDATE public.crm_solicitudes_anulacion SET version=version+1,fecha_actualizacion=now() WHERE id_solicitud=s.id_solicitud;
 INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_reserva,id_venta,evento,origen,id_usuario_actor,motivo,estados_antes,estados_despues,impacto_financiero,detalles)
 VALUES(s.id_solicitud,s.tipo_operacion,s.id_reserva,s.id_venta,'LIQUIDACION_PROPUESTA','USUARIO',p_actor,sustento,jsonb_build_object('solicitud',s.estado,'propuesta',previo),jsonb_build_object('solicitud',s.estado,'propuesta',propuesta),resumen-'huella',jsonb_build_object('ejecucionRealizada',false,'movimientoGenerado',false));
 RETURN jsonb_build_object('success',true,'idSolicitud',s.id_solicitud,'estadoSolicitud',s.estado,'version',s.version+1,'mensaje','Propuesta registrada. No autoriza ni acredita devolución o retención.');
END $function$;

CREATE OR REPLACE FUNCTION public.sp_crm_ejecutar_anulacion_sin_abonos_v1(p_actor bigint, p_solicitud bigint, p_version integer, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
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
 IF (resumen->>'pagosHistoricos')::bigint>0 OR (resumen->>'vouchersHistoricos')::bigint>0 OR (resumen->>'comprobantesVenta')::bigint>0 OR (resumen->>'importeDeclarado')::numeric>0 OR (resumen->>'cuotasHistoricas')::bigint>0 THEN
   RAISE EXCEPTION 'REVISION_OBLIGATORIA|Hay dinero, comprobantes o financiación; no se puede liberar el lote sin liquidación.';
 END IF;
 IF s.requiere_revision_financiera AND NOT EXISTS(SELECT 1 FROM public.crm_anulaciones_revisiones r WHERE r.id_revision=(SELECT max(r2.id_revision) FROM public.crm_anulaciones_revisiones r2 WHERE r2.id_solicitud=s.id_solicitud AND r2.tipo_revision='FINANCIERA') AND r.resultado='CONFORME' AND r.detalle_revision->>'huella'=resumen->>'huella' AND r.id_usuario_revisor<>p_actor AND public.fn_usuario_tiene_permiso_seguridad(r.id_usuario_revisor,'annulments.review_finance'::varchar)) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|El dictamen financiero no está vigente.'; END IF;
 IF s.tipo_operacion='VENTA' THEN
  resultado:=public.sp_crm_cancelar_venta_pendiente_v6(p_actor,s.id_venta,left(motivo,250)::varchar);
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
END $function$;
COMMIT;
