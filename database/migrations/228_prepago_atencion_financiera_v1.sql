-- 228: solicitudes de atencion de prepago; no constituye aprobacion ni pago.
BEGIN;
SET LOCAL lock_timeout='5s';
CREATE TABLE sgi_finanzas_privado.pag_atenciones_prepago_v1 (
    id_solicitud uuid PRIMARY KEY,
    id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
    id_venta bigint NOT NULL,
    id_plan_origen bigint NOT NULL,
    id_moneda integer NOT NULL,
    modalidad text NOT NULL CHECK (modalidad IN ('REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL')),
    monto_referencial numeric(14,2),
    estado text NOT NULL DEFAULT 'RECIBIDA' CHECK (estado IN
        ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION','ATENDIDA','CANCELADA')),
    version_revision integer NOT NULL DEFAULT 1 CHECK (version_revision>0),
    mensaje_finanzas text,
    creado_en timestamptz NOT NULL DEFAULT now(),
    actualizado_en timestamptz NOT NULL DEFAULT now(),
    FOREIGN KEY (id_plan_origen,id_venta,id_moneda)
        REFERENCES public.pag_planes_pago(id_plan_pago,id_venta,id_moneda),
    CHECK ((modalidad='LIQUIDACION_TOTAL' AND monto_referencial IS NULL)
        OR (modalidad<>'LIQUIDACION_TOTAL' AND monto_referencial IS NOT NULL AND monto_referencial>0)),
    CHECK (mensaje_finanzas IS NULL OR length(mensaje_finanzas)<=500)
);
CREATE UNIQUE INDEX ux_atencion_prepago_abierta_v1
ON sgi_finanzas_privado.pag_atenciones_prepago_v1(id_actor,id_venta)
WHERE estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION');
CREATE INDEX ix_atencion_prepago_plan_v1
ON sgi_finanzas_privado.pag_atenciones_prepago_v1(id_plan_origen,id_venta,id_moneda);
CREATE INDEX ix_atencion_prepago_bandeja_v1
ON sgi_finanzas_privado.pag_atenciones_prepago_v1(estado,creado_en);
CREATE TABLE sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1 (
    id_evento uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    id_solicitud uuid NOT NULL REFERENCES sgi_finanzas_privado.pag_atenciones_prepago_v1(id_solicitud),
    id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
    version_revision integer NOT NULL CHECK (version_revision>0),
    estado text NOT NULL CHECK (estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION','ATENDIDA','CANCELADA')),
    mensaje text,
    creado_en timestamptz NOT NULL DEFAULT now(),
    UNIQUE(id_solicitud,version_revision)
);
CREATE INDEX ix_atencion_evento_actor_v1 ON sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1(id_actor);
ALTER TABLE sgi_finanzas_privado.pag_atenciones_prepago_v1 ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.pag_atenciones_prepago_v1,sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1
FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE FUNCTION sgi_finanzas_privado.fn_prepago_atencion_json_v1(
    a sgi_finanzas_privado.pag_atenciones_prepago_v1)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog
AS $$
SELECT jsonb_build_object('idSolicitud',a.id_solicitud,'idVenta',a.id_venta,'idPlan',a.id_plan_origen,
    'modalidad',a.modalidad,'montoReferencial',a.monto_referencial,'estado',a.estado,
    'versionRevision',a.version_revision,'mensajeFinanzas',a.mensaje_finanzas,
    'creadoEn',a.creado_en,'actualizadoEn',a.actualizado_en,'vinculante',false,
    'pagoRegistrado',false,'advertencia','Solicitud de atencion; no es liquidacion ni confirmacion de pago.')
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(
    p_actor bigint,p_solicitud uuid,p_venta bigint,p_modalidad text,p_monto numeric)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER
SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE
    v_resumen jsonb;
    v_operacion jsonb;
    v_plan record;
    a sgi_finanzas_privado.pag_atenciones_prepago_v1%ROWTYPE;
BEGIN
    IF p_solicitud IS NULL OR p_venta IS NULL OR p_venta<=0 OR p_modalidad IS NULL
       OR p_modalidad NOT IN ('REDUCIR_PLAZO','REDUCIR_CUOTA','LIQUIDACION_TOTAL')
       OR (p_modalidad='LIQUIDACION_TOTAL' AND p_monto IS NOT NULL)
       OR (p_modalidad<>'LIQUIDACION_TOTAL' AND (p_monto IS NULL OR p_monto<=0
           OR p_monto>=1000000000000 OR p_monto<>round(p_monto,2)))
       OR p_monto::text IN ('NaN','Infinity','-Infinity')
    THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Solicitud invalida.'; END IF;
    v_resumen:=public.sp_portal_cliente_resumen_v1(p_actor);
    SELECT x.value INTO v_operacion FROM jsonb_array_elements(v_resumen->'operaciones') x(value)
        WHERE (x.value->>'id_venta')::bigint=p_venta LIMIT 1;
    IF v_operacion IS NULL THEN RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible.'; END IF;
    -- Bloqueo por venta, compartido entre solicitudes sobre el mismo contrato.
    PERFORM 1 FROM public.ven_ventas WHERE id_venta=p_venta FOR UPDATE;
    SELECT * INTO a FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 WHERE id_solicitud=p_solicitud;
    IF FOUND THEN
        IF a.id_actor<>p_actor OR a.id_venta<>p_venta OR a.modalidad<>p_modalidad
            OR a.monto_referencial IS DISTINCT FROM p_monto
        THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Identificador no disponible.'; END IF;
        RETURN sgi_finanzas_privado.fn_prepago_atencion_json_v1(a);
    END IF;
    -- Revalidar despues del bloqueo; no se exige snapshot para solicitar asistencia.
    v_resumen:=public.sp_portal_cliente_resumen_v1(p_actor);
    SELECT x.value INTO v_operacion FROM jsonb_array_elements(v_resumen->'operaciones') x(value)
        WHERE (x.value->>'id_venta')::bigint=p_venta LIMIT 1;
    IF v_operacion IS NULL THEN RAISE EXCEPTION 'PORTAL_VENTA_NO_AUTORIZADA|Venta no disponible.'; END IF;
    SELECT pp.id_plan_pago,pp.id_moneda INTO v_plan
      FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
      WHERE pp.id_venta=p_venta AND pp.es_vigente AND ep.codigo='ACTIVO'
        AND pp.id_plan_pago=(v_operacion->'financiamiento'->>'idPlanPago')::bigint
      FOR UPDATE OF pp;
    IF NOT FOUND OR v_operacion->>'modalidad'='CONTADO'
      OR v_operacion->>'estado_venta' NOT IN ('CONTRATADA','CONFIRMADA')
      THEN RAISE EXCEPTION 'PREPAGO_NO_ELEGIBLE|Financiamiento activo requerido.'; END IF;
    IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_atenciones_prepago_v1
        WHERE id_actor=p_actor AND id_venta=p_venta
        AND estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION'))
    THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Ya existe una solicitud abierta.'; END IF;
    INSERT INTO sgi_finanzas_privado.pag_atenciones_prepago_v1
        (id_solicitud,id_actor,id_venta,id_plan_origen,id_moneda,modalidad,monto_referencial)
        VALUES(p_solicitud,p_actor,p_venta,v_plan.id_plan_pago,v_plan.id_moneda,p_modalidad,p_monto)
        RETURNING * INTO a;
    INSERT INTO sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1
        (id_solicitud,id_actor,version_revision,estado)
        VALUES(p_solicitud,p_actor,1,'RECIBIDA');
    RETURN sgi_finanzas_privado.fn_prepago_atencion_json_v1(a);
EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'PREPAGO_CONFLICTO|Solicitud duplicada; consulte sus solicitudes.';
END;
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_listar_atenciones_v1(p_actor bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE v_resumen jsonb; v_items jsonb;
BEGIN
    v_resumen:=public.sp_portal_cliente_resumen_v1(p_actor);
    SELECT coalesce(jsonb_agg(t.item ORDER BY t.creado_en DESC,t.id_solicitud),'[]'::jsonb)
      INTO v_items FROM (
        SELECT a.id_solicitud,a.creado_en,sgi_finanzas_privado.fn_prepago_atencion_json_v1(a) item
        FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 a
        WHERE a.id_actor=p_actor AND EXISTS(SELECT 1 FROM jsonb_array_elements(v_resumen->'operaciones') x(value)
            WHERE (x.value->>'id_venta')::bigint=a.id_venta)
        ORDER BY a.creado_en DESC,a.id_solicitud LIMIT 100
      ) t;
    RETURN jsonb_build_object('items',v_items,'limite',100);
END;
$$;

CREATE FUNCTION sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor bigint,p_editar boolean)
RETURNS void LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
    IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
       OR (p_editar AND NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false))
       OR NOT EXISTS(SELECT 1 FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
          WHERE u.id_usuario=p_actor AND e.activo AND e.permite_acceso
          AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now()))
    THEN RAISE EXCEPTION 'PREPAGO_DENEGADO|Permiso financiero requerido.'; END IF;
END;
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_listar_atenciones_v1(p_actor bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE v_items jsonb;
BEGIN
    PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,false);
    SELECT coalesce(jsonb_agg(t.item ORDER BY t.creado_en,t.id_solicitud),'[]'::jsonb)
      INTO v_items FROM (
        SELECT a.id_solicitud,a.creado_en,sgi_finanzas_privado.fn_prepago_atencion_json_v1(a) ||
          jsonb_build_object('codigoVenta',v.codigo,'requiereVerificacionContractual',pp.politica_financiera_snapshot IS NULL,
          'tasaMensualRegistradaPct',pp.tasa_interes_pct,'planVigente',pp.es_vigente) item
        FROM sgi_finanzas_privado.pag_atenciones_prepago_v1 a
        JOIN public.ven_ventas v USING(id_venta)
        JOIN public.pag_planes_pago pp ON pp.id_plan_pago=a.id_plan_origen
        WHERE a.estado IN ('RECIBIDA','EN_REVISION','REQUIERE_INFORMACION')
        ORDER BY a.creado_en,a.id_solicitud LIMIT 100
      ) t;
    RETURN jsonb_build_object('items',v_items,'limite',100);
END;
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(
    p_actor bigint,p_solicitud uuid,p_version integer,p_estado text,p_mensaje text)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE a sgi_finanzas_privado.pag_atenciones_prepago_v1%ROWTYPE; v_mensaje text;
BEGIN
    PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
    v_mensaje:=nullif(btrim(p_mensaje),'');
    IF p_solicitud IS NULL OR p_version IS NULL OR p_version<=0 OR p_estado IS NULL
       OR p_estado NOT IN ('EN_REVISION','REQUIERE_INFORMACION','ATENDIDA','CANCELADA')
       OR length(coalesce(v_mensaje,''))>500
       OR (p_estado<>'EN_REVISION' AND v_mensaje IS NULL)
    THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Revision invalida.'; END IF;
    SELECT * INTO a FROM sgi_finanzas_privado.pag_atenciones_prepago_v1
        WHERE id_solicitud=p_solicitud FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Solicitud no disponible.'; END IF;
    IF a.version_revision=p_version+1 AND a.estado=p_estado AND a.mensaje_finanzas IS NOT DISTINCT FROM v_mensaje
       AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1 e
          WHERE e.id_solicitud=p_solicitud AND e.version_revision=a.version_revision AND e.id_actor=p_actor)
    THEN RETURN sgi_finanzas_privado.fn_prepago_atencion_json_v1(a); END IF;
    IF a.version_revision<>p_version OR a.estado IN ('ATENDIDA','CANCELADA') OR a.estado=p_estado
       OR (a.estado='RECIBIDA' AND p_estado NOT IN ('EN_REVISION','CANCELADA'))
       OR (a.estado='REQUIERE_INFORMACION' AND p_estado NOT IN ('EN_REVISION','CANCELADA'))
    THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Estado o version de revision invalida.'; END IF;
    UPDATE sgi_finanzas_privado.pag_atenciones_prepago_v1 SET estado=p_estado,
       mensaje_finanzas=v_mensaje,version_revision=version_revision+1,actualizado_en=now()
       WHERE id_solicitud=p_solicitud RETURNING * INTO a;
    INSERT INTO sgi_finanzas_privado.pag_atenciones_prepago_eventos_v1
        (id_solicitud,id_actor,version_revision,estado,mensaje)
        VALUES(p_solicitud,p_actor,a.version_revision,p_estado,v_mensaje);
    RETURN sgi_finanzas_privado.fn_prepago_atencion_json_v1(a);
END;
$$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_atencion_json_v1(sgi_finanzas_privado.pag_atenciones_prepago_v1),
    sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(bigint,boolean),
    sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(bigint,uuid,bigint,text,numeric),
    sgi_finanzas_privado.sp_portal_prepago_listar_atenciones_v1(bigint),
    sgi_finanzas_privado.sp_fin_prepago_listar_atenciones_v1(bigint),
    sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(bigint,uuid,integer,text,text)
FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_portal_prepago_solicitar_atencion_v1(bigint,uuid,bigint,text,numeric),
    sgi_finanzas_privado.sp_portal_prepago_listar_atenciones_v1(bigint),
    sgi_finanzas_privado.sp_fin_prepago_listar_atenciones_v1(bigint),
    sgi_finanzas_privado.sp_fin_prepago_revisar_atencion_v1(bigint,uuid,integer,text,text)
TO sigi_app_user,sgi_backend_user;
COMMIT;
