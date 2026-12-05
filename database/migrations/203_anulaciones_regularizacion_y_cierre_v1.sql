-- 203: Regularización jurídica y financiera verificable. No ordena transferencias.
BEGIN;
CREATE TABLE public.crm_anulaciones_regularizacion(
 id_solicitud bigint PRIMARY KEY REFERENCES public.crm_solicitudes_anulacion(id_solicitud) ON DELETE RESTRICT,
 huella_propuesta text NOT NULL,
 huella_operacion text NOT NULL,
 mecanismo varchar(40) NOT NULL CHECK(mecanismo IN ('MUTUO_DISENSO','RESOLUCION_JUDICIAL','REQUERIMIENTO_NOTARIAL','CLAUSULA_RESOLUTORIA','CANCELACION_COMERCIAL','CADUCIDAD_SEPARACION')),
 liberar_lote boolean NOT NULL,
 id_evidencia_legal bigint NOT NULL REFERENCES public.crm_anulaciones_evidencias_legales(id_evidencia) ON DELETE RESTRICT,
 id_revisor_legal bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha_legal timestamptz NOT NULL DEFAULT now(),
 id_autorizador bigint REFERENCES public.seg_usuarios(id_usuario),
 fecha_autorizacion timestamptz,
 id_revisor_finanzas bigint REFERENCES public.seg_usuarios(id_usuario),
 id_evidencia_pago bigint UNIQUE REFERENCES public.crm_anulaciones_evidencias_legales(id_evidencia) ON DELETE RESTRICT,
 hash_pago text UNIQUE,
 id_movimiento bigint UNIQUE REFERENCES public.fin_movimientos(id_movimiento) ON DELETE RESTRICT,
 fecha_liquidacion timestamptz,
 id_ejecutor bigint REFERENCES public.seg_usuarios(id_usuario),
 fecha_cierre timestamptz,
 CHECK((id_autorizador IS NULL)=(fecha_autorizacion IS NULL)),
 CHECK((id_revisor_finanzas IS NULL)=(fecha_liquidacion IS NULL)),
 CHECK((id_ejecutor IS NULL)=(fecha_cierre IS NULL)),
 CHECK(fecha_liquidacion IS NULL OR fecha_autorizacion IS NOT NULL),
 CHECK(fecha_cierre IS NULL OR fecha_liquidacion IS NOT NULL),
 CHECK((id_movimiento IS NULL)=(id_evidencia_pago IS NULL)),
 CHECK((hash_pago IS NULL)=(id_evidencia_pago IS NULL))
);
ALTER TABLE public.crm_anulaciones_regularizacion ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.crm_anulaciones_regularizacion FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
ALTER TABLE public.crm_anulaciones_evidencias_legales DROP CONSTRAINT crm_anulaciones_evidencias_legales_tipo_documento_check,
 ADD CONSTRAINT crm_anulaciones_evidencias_legales_tipo_documento_check CHECK(tipo_documento IN ('INFORME_LEGAL','ACUERDO_RESOLUCION','CARTA_NOTARIAL','OTRO_SUSTENTO','SUSTENTO_CIERRE','COMPROBANTE_DEVOLUCION'));
INSERT INTO public.fin_categorias(id_tipo_movimiento_financiero,codigo,nombre,descripcion)
 SELECT id_tipo_movimiento_financiero,'DEVOLUCION_ANULACION','Devolución por resolución','Egreso real acreditado de liquidación de expediente' FROM public.cfg_tipos_movimiento_financiero WHERE codigo='EGRESO'
 AND NOT EXISTS(SELECT 1 FROM public.fin_categorias WHERE codigo='DEVOLUCION_ANULACION');
CREATE FUNCTION sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud bigint,p_evidencia bigint,p_tipo text) RETURNS boolean LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM public.crm_anulaciones_evidencias_legales e JOIN storage.objects o ON o.id=e.storage_object_id AND o.bucket_id=e.bucket AND o.name=e.clave_archivo WHERE e.id_solicitud=p_solicitud AND e.id_evidencia=p_evidencia AND e.tipo_documento=p_tipo AND o.updated_at=e.storage_updated_at AND o.metadata->>'mimetype'='application/pdf' AND (CASE WHEN o.metadata->>'size' ~ '^[0-9]+$' THEN (o.metadata->>'size')::bigint END)=e.tamano_bytes);
$$;
CREATE FUNCTION sgi_finanzas_privado.fn_anulacion_huella_operacion_v1(p_solicitud bigint) RETURNS text LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT md5(jsonb_build_object('tipo',s.tipo_operacion,'venta',to_jsonb(v),'reserva',to_jsonb(r),'contratos',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id_contrato) FROM public.ven_contratos c WHERE c.id_venta=s.id_venta),'[]'::jsonb))::text)
 FROM public.crm_solicitudes_anulacion s LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta LEFT JOIN public.ven_reservas r ON r.id_reserva=coalesce(s.id_reserva,v.id_reserva) WHERE s.id_solicitud=p_solicitud;
$$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_anulacion_evidencia_v1(bigint,bigint,text),sgi_finanzas_privado.fn_anulacion_huella_operacion_v1(bigint) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.fn_crm_resumen_financiero_anulacion_v1(p_tipo character varying, p_id_operacion bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_reserva bigint;
 v_snapshot jsonb;
 v_huella text;
BEGIN
 IF p_tipo NOT IN ('VENTA','SEPARACION')
    OR p_id_operacion IS NULL OR p_id_operacion<=0 THEN
   RAISE EXCEPTION 'DATOS_INVALIDOS|Identificadores de resumen financiero.';
 END IF;
 IF p_tipo='VENTA' THEN
   SELECT id_reserva INTO v_reserva FROM public.ven_ventas
   WHERE id_venta=p_id_operacion;
   IF NOT FOUND THEN RAISE EXCEPTION 'OPERACION_NO_EXISTE|No existe la venta.'; END IF;
 ELSE
   IF NOT EXISTS(SELECT 1 FROM public.ven_reservas WHERE id_reserva=p_id_operacion)
   THEN RAISE EXCEPTION 'OPERACION_NO_EXISTE|No existe la separacion.'; END IF;
   v_reserva:=p_id_operacion;
 END IF;

 WITH pagos AS (
   SELECT p.*
   FROM public.pag_pagos p
   WHERE (NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND
     ((p_tipo='SEPARACION' AND p.id_reserva=p_id_operacion) OR (p_tipo='VENTA' AND (p.id_venta=p_id_operacion OR p.id_reserva=v_reserva))))
     OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=v_reserva)
 ), vouchers AS (
   SELECT vo.* FROM public.pag_vouchers vo
   JOIN pagos p ON p.id_pago=vo.id_pago
 ), planes AS (
   SELECT pp.* FROM public.pag_planes_pago pp
   WHERE p_tipo='VENTA' AND pp.id_venta=p_id_operacion
 ), cuotas AS (
   SELECT c.* FROM public.pag_cuotas c
   JOIN planes pp ON pp.id_plan_pago=c.id_plan_pago
 )
 SELECT jsonb_build_object(
   'pagosNoAnulados',
     (SELECT count(*) FROM pagos p JOIN public.cfg_estados_pago e
       ON e.id_estado_pago=p.id_estado_pago
       WHERE e.codigo<>'ANULADO'),
   'vouchersNoRechazados',
     (SELECT count(*) FROM vouchers vo JOIN public.cfg_estados_voucher e
       ON e.id_estado_voucher=vo.id_estado_voucher
       WHERE e.codigo<>'RECHAZADO'),
   'planesAbiertos',
     (SELECT count(*) FROM planes pp JOIN public.cfg_estados_plan_pago e
       ON e.id_estado_plan_pago=pp.id_estado_plan_pago
       WHERE pp.es_vigente OR e.codigo IN ('ACTIVO','PENDIENTE')),
   'cuotasNoAnuladas',
     (SELECT count(*) FROM cuotas c JOIN public.cfg_estados_cuota e
       ON e.id_estado_cuota=c.id_estado_cuota
       WHERE e.codigo<>'ANULADA'),
   'pagosHistoricos',(SELECT count(*) FROM pagos),
   'creditoDistribuido',coalesce((SELECT sum(d.monto) FROM public.pag_separaciones_grupo_distribucion_v1 d JOIN public.pag_pagos pg USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE d.id_reserva=v_reserva AND ep.codigo='CONFIRMADO'),0),
   'vouchersHistoricos',(SELECT count(*) FROM vouchers),
   'planesHistoricos',(SELECT count(*) FROM planes),
   'cuotasHistoricas',(SELECT count(*) FROM cuotas)
 ) INTO v_snapshot;

 WITH pagos AS (
   SELECT p.id_pago,p.id_estado_pago,p.monto,p.fecha_actualizacion
   FROM public.pag_pagos p
   WHERE (NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AND
     ((p_tipo='SEPARACION' AND p.id_reserva=p_id_operacion) OR (p_tipo='VENTA' AND (p.id_venta=p_id_operacion OR p.id_reserva=v_reserva))))
     OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=v_reserva)
 ), vouchers AS (
   SELECT vo.id_voucher,vo.id_estado_voucher,vo.fecha_actualizacion
   FROM public.pag_vouchers vo
   JOIN pagos p ON p.id_pago=vo.id_pago
 ), planes AS (
   SELECT pp.id_plan_pago,pp.id_estado_plan_pago,pp.es_vigente,
          pp.fecha_actualizacion
   FROM public.pag_planes_pago pp
   WHERE p_tipo='VENTA' AND pp.id_venta=p_id_operacion
 ), cuotas AS (
   SELECT c.id_cuota,c.id_estado_cuota,c.monto_cuota,c.fecha_actualizacion
   FROM public.pag_cuotas c JOIN planes pp ON pp.id_plan_pago=c.id_plan_pago
 )
 SELECT md5((
   jsonb_build_object(
    'pagos',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.id_pago) FROM pagos p),'[]'::jsonb),
    'vouchers',coalesce((SELECT jsonb_agg(to_jsonb(vo) ORDER BY vo.id_voucher) FROM vouchers vo),'[]'::jsonb),
    'planes',coalesce((SELECT jsonb_agg(to_jsonb(pp) ORDER BY pp.id_plan_pago) FROM planes pp),'[]'::jsonb),
    'cuotas',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id_cuota) FROM cuotas c),'[]'::jsonb)
   )
 )::text) INTO v_huella;

 IF p_tipo='VENTA' THEN
   v_snapshot:=v_snapshot||jsonb_build_object(
    'declaracionesPendientes',(SELECT count(*) FROM public.ven_ventas_medios_pago WHERE id_venta=p_id_operacion AND monto_pendiente_revision>0 AND estado_revision IN ('PENDIENTE','APROBADO') AND NOT EXISTS(SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE pg.id_venta=p_id_operacion AND ep.codigo='CONFIRMADO' AND pg.id_plan_pago IS NULL)),
    'comprobantesVenta',(SELECT count(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_id_operacion),
    'importeDeclarado',coalesce((SELECT sum(monto_pendiente_revision) FROM public.ven_ventas_medios_pago WHERE id_venta=p_id_operacion),0),
    'desglosesPendientes',(SELECT count(*) FROM public.fin_ventas_desglose_comprobantes_v1 WHERE id_venta=p_id_operacion AND estado<>'CONCILIADO'));
   v_huella:=md5(v_huella||coalesce((SELECT jsonb_agg(to_jsonb(m))::text FROM public.ven_ventas_medios_pago m WHERE m.id_venta=p_id_operacion),'[]')||coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.id_comprobante)::text FROM public.ven_ventas_comprobantes c WHERE c.id_venta=p_id_operacion),'[]'));
   v_huella:=md5(v_huella||coalesce((SELECT jsonb_agg(to_jsonb(d) ORDER BY d.id_desglose)::text FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=p_id_operacion),'[]'));
 ELSE
   v_snapshot:=v_snapshot||jsonb_build_object('declaracionesPendientes',0,'comprobantesVenta',0,'importeDeclarado',0,'desglosesPendientes',0);
 END IF;
 -- Separaciones agrupadas se valoran por su distribución, nunca por el pago completo.
 WITH importes AS (
  SELECT p.id_pago,p.monto,e.codigo estado
  FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
  WHERE NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 g WHERE g.id_pago=p.id_pago)
    AND ((p_tipo='VENTA' AND p.id_venta=p_id_operacion) OR p.id_reserva=v_reserva)
  UNION ALL
  SELECT p.id_pago,d.monto,e.codigo
  FROM public.pag_separaciones_grupo_distribucion_v1 d JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago e USING(id_estado_pago)
  WHERE d.id_reserva=v_reserva
 ), datos AS (
  SELECT i.*,(SELECT coalesce(sum(f.monto),0) FROM public.fin_movimientos f JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero) JOIN public.fin_categorias c USING(id_categoria) JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) JOIN public.fin_cuentas_financieras cf USING(id_cuenta_financiera) JOIN public.pag_pagos p ON p.id_pago=f.id_pago WHERE f.id_pago=i.id_pago AND e.codigo='CONFIRMADO' AND t.codigo='INGRESO' AND cf.id_moneda=p.id_moneda)=(SELECT p.monto FROM public.pag_pagos p WHERE p.id_pago=i.id_pago) AS conciliado
  FROM importes i
 )
 SELECT v_snapshot||jsonb_build_object('importeConfirmado',coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO'),0),'importeConciliado',coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO' AND conciliado),0),'importeEnRevision',coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO'),0)) INTO v_snapshot FROM datos;
 v_snapshot:=v_snapshot||jsonb_build_object('moneda',coalesce((SELECT m.codigo FROM public.ven_ventas v JOIN public.cfg_monedas m USING(id_moneda) WHERE p_tipo='VENTA' AND v.id_venta=p_id_operacion),(SELECT m.codigo FROM public.ven_reservas r JOIN public.cfg_monedas m USING(id_moneda) WHERE p_tipo='SEPARACION' AND r.id_reserva=p_id_operacion)));
 v_huella:=md5(v_huella||v_snapshot::text);
 RETURN v_snapshot || jsonb_build_object('huella',v_huella);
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
   AND ((s.tipo_operacion='VENTA' AND s.requiere_revision_legal) OR s.requiere_revision_financiera OR s.estado='APROBADA' OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion x WHERE x.id_solicitud=s.id_solicitud))
),false)
WHERE p_actor IS NOT NULL AND p_actor>0
  AND coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'annulments.view'::varchar),false)
  AND p_solicitud IS NOT NULL AND p_solicitud>0;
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

  IF NOT FOUND OR NOT ((v_s.estado='PENDIENTE_LEGAL' AND v_s.tipo_operacion='VENTA' AND v_s.requiere_revision_legal) OR v_s.estado='APROBADA' OR (v_s.estado='EJECUTADA' AND v_s.categoria_motivo='PLAZO_VENCIDO' AND v_s.requiere_revision_financiera)) OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion x WHERE x.id_solicitud=p_solicitud AND x.fecha_cierre IS NOT NULL) THEN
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
      AND b.allowed_mime_types=ARRAY['application/pdf']::text[]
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
    OR p_nombre_original !~* '\.pdf$'
    OR p_nombre_original ~ '[/\\[:cntrl:]]' THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Nombre PDF invalido.';
 END IF;
 IF p_hash_sha256 IS NULL OR p_hash_sha256 !~ '^[a-fA-F0-9]{64}$' THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|El backend debe calcular SHA-256 del PDF.';
 END IF;

 v_autorizacion := public.sp_crm_autorizar_carga_evidencia_legal_v1(
    p_actor,p_solicitud);
 IF v_tipo IN ('SUSTENTO_CIERRE','COMPROBANTE_DEVOLUCION') AND NOT EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.id_solicitud=p_solicitud AND s.estado IN ('APROBADA','EJECUTADA')) THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La evidencia de cierre corresponde a la regularización.'; END IF;

 IF p_clave_archivo IS NULL
    OR p_clave_archivo !~ (
      '^expedientes/'||p_solicitud::text||
      '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$'
    ) THEN
    RAISE EXCEPTION 'ARCHIVO_INVALIDO|Ruta del PDF ajena a la solicitud.';
 END IF;

 -- Serializar registros y cambios de estado del expediente.
 SELECT id_venta,id_reserva,tipo_operacion INTO v_id_venta,v_id_reserva,v_tipo_operacion
 FROM public.crm_solicitudes_anulacion
 WHERE id_solicitud=p_solicitud FOR UPDATE;

 v_autorizacion := public.sp_crm_autorizar_carga_evidencia_legal_v1(
    p_actor,p_solicitud);

 SELECT o.id,(o.metadata->>'size')::bigint,
        o.metadata->>'mimetype',o.updated_at
 INTO v_id_storage,v_tamano,v_mime,v_actualizado
 FROM storage.objects o
 WHERE o.bucket_id='anulaciones-legales-private'
   AND o.name=p_clave_archivo;

 IF v_id_storage IS NULL THEN
    RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Cargue primero el PDF en Storage privado.';
 END IF;
 IF v_tamano IS NULL OR v_tamano NOT BETWEEN 1 AND 10485760
    OR v_mime IS DISTINCT FROM 'application/pdf'
    OR v_actualizado IS NULL THEN
    RAISE EXCEPTION 'ARCHIVO_INVALIDO|Formato o tamaño del PDF no permitido.';
 END IF;

 SELECT * INTO v_registro
 FROM public.crm_anulaciones_evidencias_legales
 WHERE clave_archivo=p_clave_archivo;

 IF FOUND THEN
    IF v_registro.id_solicitud=p_solicitud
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
   btrim(p_nombre_original),'application/pdf',v_tamano,lower(p_hash_sha256),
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
   'Registro de PDF legal para evaluacion de anulacion',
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

CREATE OR REPLACE FUNCTION public.sp_crm_listar_evidencias_legales_v1(p_actor bigint, p_solicitud bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_s public.crm_solicitudes_anulacion%ROWTYPE;
  v_items jsonb;
BEGIN
  IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Actor o solicitud invalida.';
  END IF;

  IF NOT coalesce(public.fn_crm_puede_acceder_expediente_legal_v1(
       p_actor,p_solicitud),false) THEN
     RAISE EXCEPTION 'DENEGADO|No esta autorizado a leer este expediente legal.';
  END IF;

  SELECT * INTO v_s FROM public.crm_solicitudes_anulacion
  WHERE id_solicitud=p_solicitud;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe expediente legal de venta.';
  END IF;



  SELECT coalesce(jsonb_agg(jsonb_build_object(
       'idEvidencia',e.id_evidencia,
       'idSolicitud',e.id_solicitud,
       'tipoDocumento',e.tipo_documento,
       'nombreOriginal',e.nombre_original,
       'tamanoBytes',e.tamano_bytes,
       'fechaRegistro',e.fecha_registro,
       'idUsuarioRegistro',e.id_usuario_registro,
       'archivoDisponible',
          (o.id IS NOT NULL
           AND o.id=e.storage_object_id
           AND o.updated_at=e.storage_updated_at
           AND o.metadata->>'mimetype'='application/pdf'
           AND (CASE
             WHEN (o.metadata->>'size') ~ '^[0-9]+$'
             THEN (o.metadata->>'size')::bigint=e.tamano_bytes
             ELSE false
           END))
      ) ORDER BY e.fecha_registro DESC,e.id_evidencia DESC),'[]'::jsonb)
  INTO v_items
  FROM public.crm_anulaciones_evidencias_legales e
  LEFT JOIN storage.objects o
    ON o.bucket_id=e.bucket AND o.name=e.clave_archivo
   AND o.id=e.storage_object_id
  WHERE e.id_solicitud=p_solicitud;

  RETURN jsonb_build_object(
     'items',v_items,
     'total',jsonb_array_length(v_items),
     'idSolicitud',p_solicitud,
     'estadoSolicitud',v_s.estado,
     'tipoOperacion',v_s.tipo_operacion
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_autorizar_lectura_evidencia_legal_v1(p_actor bigint, p_solicitud bigint, p_evidencia bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_s public.crm_solicitudes_anulacion%ROWTYPE;
  v_e public.crm_anulaciones_evidencias_legales%ROWTYPE;
  v_mime text;
  v_size bigint;
  v_storage uuid;
  v_actualizado timestamptz;
BEGIN
  IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0
     OR p_evidencia IS NULL OR p_evidencia<=0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Actor, solicitud o evidencia invalida.';
  END IF;

  IF NOT coalesce(public.fn_crm_puede_acceder_expediente_legal_v1(
       p_actor,p_solicitud),false) THEN
     RAISE EXCEPTION 'DENEGADO|No esta autorizado a leer este expediente legal.';
  END IF;

  SELECT * INTO v_s FROM public.crm_solicitudes_anulacion
  WHERE id_solicitud=p_solicitud;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|Expediente no disponible.';
  END IF;

  SELECT * INTO v_e FROM public.crm_anulaciones_evidencias_legales
  WHERE id_evidencia=p_evidencia AND id_solicitud=p_solicitud;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'EVIDENCIA_NO_EXISTE|El documento no pertenece a esta solicitud.';
  END IF;

  SELECT o.id,o.updated_at,o.metadata->>'mimetype',
         CASE WHEN o.metadata->>'size' ~ '^[0-9]+$'
              THEN (o.metadata->>'size')::bigint ELSE NULL END
  INTO v_storage,v_actualizado,v_mime,v_size
  FROM storage.objects o
  WHERE o.bucket_id='anulaciones-legales-private'
    AND o.name=v_e.clave_archivo;

  IF v_storage IS DISTINCT FROM v_e.storage_object_id
     OR v_actualizado IS DISTINCT FROM v_e.storage_updated_at
     OR v_mime IS DISTINCT FROM 'application/pdf'
     OR v_size IS DISTINCT FROM v_e.tamano_bytes THEN
    RAISE EXCEPTION 'EVIDENCIA_ALTERADA|El archivo no esta disponible o cambio desde su registro.';
  END IF;

  RETURN jsonb_build_object(
    'autorizado',true,
    'idSolicitud',p_solicitud,
    'idEvidencia',p_evidencia,
    'bucket',v_e.bucket,
    'claveArchivo',v_e.clave_archivo,
    'nombreOriginal',v_e.nombre_original,
    'tipoMime','application/pdf',
    'tamanoBytes',v_e.tamano_bytes,
    'hashSha256',btrim(v_e.hash_sha256)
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
 IF EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion r WHERE r.id_solicitud=p_solicitud AND r.fecha_autorizacion IS NOT NULL) THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|La liquidación ya fue autorizada; no puede sobrescribirse.'; END IF;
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
      AND (v_estado='' OR a.estado=v_estado OR (v_estado='REGULARIZACION' AND (a.estado='APROBADA' OR (a.estado='EJECUTADA' AND (a.categoria_motivo='PLAZO_VENCIDO' AND a.requiere_revision_financiera OR EXISTS(SELECT 1 FROM public.crm_anulaciones_regularizacion z WHERE z.id_solicitud=a.id_solicitud))))))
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
CREATE FUNCTION public.sp_crm_regularizar_anulacion_v1(p_actor bigint,p_solicitud bigint,p_version integer,p_accion varchar,p_sustento text,p_evidencia bigint DEFAULT NULL,p_cuenta bigint DEFAULT NULL,p_fecha date DEFAULT NULL,p_referencia varchar DEFAULT NULL,p_mecanismo varchar DEFAULT NULL,p_liberar boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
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
   IF z.fecha_autorizacion IS NULL OR z.fecha_liquidacion IS NOT NULL OR p_actor=z.id_autorizador THEN RAISE EXCEPTION 'TRANSICION_INVALIDA|Se requiere autorización y verificación financiera independiente.'; END IF;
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
   IF z.fecha_liquidacion IS NULL OR z.id_revisor_finanzas=p_actor OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(z.id_revisor_finanzas,'annulments.review_finance'::varchar),false) THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Falta verificación financiera independiente.'; END IF;
   IF li.devolucion>0 AND (NOT sgi_finanzas_privado.fn_anulacion_evidencia_v1(p_solicitud,z.id_evidencia_pago,'COMPROBANTE_DEVOLUCION') OR NOT EXISTS(SELECT 1 FROM public.fin_movimientos f JOIN public.cfg_estados_movimiento_financiero e USING(id_estado_movimiento_financiero) JOIN public.fin_categorias c USING(id_categoria) WHERE f.id_movimiento=z.id_movimiento AND e.codigo='CONFIRMADO' AND c.codigo='DEVOLUCION_ANULACION' AND f.monto=li.devolucion)) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|El egreso acreditado ya no está vigente.'; END IF;
   IF NOT v_es_caducidad THEN
    IF s.tipo_operacion='VENTA' THEN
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
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_regularizar_anulacion_v1(bigint,bigint,integer,varchar,text,bigint,bigint,date,varchar,varchar,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_regularizar_anulacion_v1(bigint,bigint,integer,varchar,text,bigint,bigint,date,varchar,varchar,boolean) TO sigi_app_user,sgi_backend_user;

COMMIT;
