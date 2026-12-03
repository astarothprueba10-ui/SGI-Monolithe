-- 195: una sola bandeja para inicial y contado. Conserva el legado únicamente para auditoría.
BEGIN;
DO $$
BEGIN
 IF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 c JOIN public.pag_pagos p USING(id_pago)
 JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE e.codigo='REGISTRADO')
 THEN RAISE EXCEPTION 'INICIALES_PENDIENTES_LEGADO|Regularice los comprobantes del flujo anterior antes de consolidar.'; END IF;
END $$;
CREATE TABLE sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2(
 id_carga uuid PRIMARY KEY REFERENCES public.pag_cargas_voucher_inicial_v1(id_carga),
 id_venta bigint NOT NULL UNIQUE REFERENCES public.ven_ventas(id_venta),
 id_comprobante bigint NOT NULL UNIQUE REFERENCES public.ven_ventas_comprobantes(id_comprobante),
 fecha_registro timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_opciones_inicial_venta_v2(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_limite integer DEFAULT 60)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_items jsonb;v_metodos jsonb;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Sin permisos para comprobantes de inicial.'; END IF;
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100
    OR length(coalesce(p_busqueda,''))>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
 WITH planes AS (
  SELECT pp.id_plan_pago,pp.id_venta,v.codigo AS codigo_venta,
    pp.monto_inicial AS inicial_adicional_pactada,
    pp.monto_reserva_aplicada AS reserva_ya_acreditada,
    l.codigo AS lote,ip.nombre AS proyecto,titular.comprador,mon.codigo AS moneda,
    coalesce((
      SELECT sum(a.monto_aplicado)
      FROM public.pag_aplicaciones_pago a
      JOIN public.cfg_tipos_aplicacion_pago t
        ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND t.codigo='INICIAL'
      JOIN public.pag_pagos p ON p.id_pago=a.id_pago
        AND p.id_plan_pago=pp.id_plan_pago AND p.id_venta=pp.id_venta
      JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
        AND e.codigo='CONFIRMADO'
      WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo
    ),0) AS inicial_abonada
  FROM public.pag_planes_pago pp
  JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
    AND ep.codigo='ACTIVO'
  JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
  JOIN public.cfg_monedas mon ON mon.id_moneda=pp.id_moneda
  LEFT JOIN LATERAL (SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) comprador FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente JOIN public.core_personas per ON per.id_persona=cl.id_persona WHERE vc.id_venta=v.id_venta AND vc.titular=true ORDER BY vc.id_cliente LIMIT 1) titular ON true
  WHERE pp.es_vigente AND pp.monto_inicial>0 AND NOT v.validacion_previa_requerida
    AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v.id_venta)
    AND NOT EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago m WHERE m.id_venta=v.id_venta)
    AND NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v.id_venta)
    AND EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
      WHERE ct.id_venta=pp.id_venta AND ct.fecha_firma IS NOT NULL
        AND ec.codigo='VIGENTE')
 )
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id_plan_pago),'[]'::jsonb)
 INTO v_items
 FROM (
  SELECT id_plan_pago,id_venta,codigo_venta,
    inicial_adicional_pactada,reserva_ya_acreditada,lote,proyecto,comprador,moneda,
    inicial_abonada,
    greatest(0,inicial_adicional_pactada-inicial_abonada) saldo_pendiente
  FROM planes
  WHERE inicial_adicional_pactada>inicial_abonada
    AND (coalesce(btrim(p_busqueda),'')='' OR
      codigo_venta ILIKE '%'||btrim(p_busqueda)||'%' OR lote ILIKE '%'||btrim(p_busqueda)||'%')
  ORDER BY id_plan_pago LIMIT p_limite
 ) x;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idMetodoPago',id_metodo_pago,'codigo',codigo,'nombre',nombre)
    ORDER BY id_metodo_pago),'[]'::jsonb)
 INTO v_metodos FROM public.cfg_metodos_pago WHERE activo;
 RETURN jsonb_build_object('items',v_items,'metodos',v_metodos);
END;
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_preparar_inicial_venta_v2(p_actor bigint, p_venta bigint, p_plan bigint, p_monto numeric, p_metodo integer, p_fecha_operacion date, p_numero_operacion character varying, p_nombre_archivo character varying, p_mime character varying, p_tamanio bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_id uuid:=gen_random_uuid();v_lote bigint;v_saldo numeric;v_ext varchar;
 v_clave varchar;v_numero varchar;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Sin permiso finance.create.'; END IF;
 IF p_venta IS NULL OR p_venta<=0 OR p_plan IS NULL OR p_plan<=0
    OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
    OR p_metodo IS NULL OR p_metodo<=0
    OR p_fecha_operacion IS NULL
    OR p_fecha_operacion>(now() AT TIME ZONE 'America/Lima')::date
    OR p_fecha_operacion<(now() AT TIME ZONE 'America/Lima')::date-365
    OR p_mime NOT IN('application/pdf','image/jpeg','image/png','image/webp')
    OR p_tamanio IS NULL OR p_tamanio NOT BETWEEN 1 AND 5242880
    OR p_nombre_archivo IS NULL OR length(btrim(p_nombre_archivo)) NOT BETWEEN 1 AND 180
    OR p_nombre_archivo ~ '[[:cntrl:]/]' OR strpos(p_nombre_archivo,chr(92))>0
    OR length(coalesce(p_numero_operacion,''))>100
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Datos del pago o archivo incorrectos.'; END IF;
 IF (p_mime='application/pdf' AND lower(p_nombre_archivo) !~ '\.pdf$')
  OR (p_mime='image/jpeg' AND lower(p_nombre_archivo) !~ '\.(jpg|jpeg)$')
  OR (p_mime='image/png' AND lower(p_nombre_archivo) !~ '\.png$')
  OR (p_mime='image/webp' AND lower(p_nombre_archivo) !~ '\.webp$')
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Extensión incompatible con MIME.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago
    WHERE id_metodo_pago=p_metodo AND activo)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Método inactivo.'; END IF;

 SELECT v.id_lote,greatest(0,pp.monto_inicial-coalesce((
   SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a
   JOIN public.cfg_tipos_aplicacion_pago t
      ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND t.codigo='INICIAL'
   JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=pp.id_plan_pago
   JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago AND e.codigo='CONFIRMADO'
   WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo
 ),0))
 INTO v_lote,v_saldo
 FROM public.pag_planes_pago pp
 JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
 JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
 WHERE pp.id_plan_pago=p_plan AND pp.id_venta=p_venta
    AND pp.es_vigente AND pp.monto_inicial>0 AND ep.codigo='ACTIVO' AND NOT v.validacion_previa_requerida
    AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v.id_venta)
    AND NOT EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago m WHERE m.id_venta=v.id_venta)
    AND NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v.id_venta)
    AND EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
      WHERE ct.id_venta=p_venta AND ec.codigo='VIGENTE'
        AND ct.fecha_firma IS NOT NULL);
 IF v_lote IS NULL OR v_saldo IS NULL OR p_monto IS DISTINCT FROM v_saldo OR v_saldo<=0
 THEN RAISE EXCEPTION 'INICIAL_NO_DISPONIBLE|No existe inicial adicional exigible.'; END IF;
 v_numero:=nullif(btrim(p_numero_operacion),'');
 v_ext:=CASE p_mime WHEN 'application/pdf' THEN 'pdf'
   WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' ELSE 'webp' END;
 v_clave:='ventas/p-'||p_venta||'/l-'||v_lote||'/'||v_id::text||'.'||v_ext;
 INSERT INTO public.pag_cargas_voucher_inicial_v1(
   id_carga,id_actor,id_venta,id_plan_pago,monto,id_metodo_pago,
   fecha_operacion,numero_operacion,nombre_archivo,tipo_mime,tamanio_bytes,
   clave_archivo,expira_en
 ) VALUES(
   v_id,p_actor,p_venta,p_plan,p_monto,p_metodo,
   p_fecha_operacion,v_numero,btrim(p_nombre_archivo),p_mime,p_tamanio,
   v_clave,now()+interval '30 minutes'
 );
 RETURN jsonb_build_object('idCarga',v_id,
   'bucket','vouchers-ventas-private','claveArchivo',v_clave,
   'tipoMime',p_mime,'maxBytes',5242880,'expiresInSeconds',1800,
   'saldoInicialAdicional',v_saldo,'destino','INICIAL');
END;
$function$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_registrar_inicial_venta_v2(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE r public.pag_cargas_voucher_inicial_v1%ROWTYPE; existente record; saldo numeric; comp bigint; codmet varchar;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.create'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Sin permiso para declarar una inicial.'; END IF;
 SELECT * INTO r FROM public.pag_cargas_voucher_inicial_v1 WHERE id_carga=p_carga;
 IF NOT FOUND OR r.id_actor<>p_actor THEN RAISE EXCEPTION 'CARGA_NO_DISPONIBLE|Carga no autorizada.'; END IF;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=r.id_venta FOR UPDATE;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=r.id_plan_pago FOR UPDATE;
 SELECT * INTO r FROM public.pag_cargas_voucher_inicial_v1 WHERE id_carga=p_carga FOR UPDATE;
 SELECT * INTO existente FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 WHERE id_carga=p_carga;
 IF FOUND THEN RETURN jsonb_build_object('idVenta',existente.id_venta,'idComprobante',existente.id_comprobante,'reutilizado',true); END IF;
 IF r.id_pago IS NOT NULL OR r.expira_en<now()
 OR EXISTS(SELECT 1 FROM public.ven_ventas_medios_pago m WHERE m.id_venta=r.id_venta)
 OR EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes c WHERE c.id_venta=r.id_venta)
 OR NOT EXISTS(SELECT 1 FROM public.ven_ventas v WHERE v.id_venta=r.id_venta AND NOT v.validacion_previa_requerida)
 OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(r.id_venta)
 THEN RAISE EXCEPTION 'INICIAL_NO_DISPONIBLE|La venta ya tiene un cobro o cambió de estado.'; END IF;
 SELECT codigo INTO codmet FROM public.cfg_metodos_pago WHERE id_metodo_pago=r.id_metodo_pago AND activo;
 IF codmet IS NULL OR codmet NOT IN('EFECTIVO','TRANSFERENCIA','DEPOSITO','YAPE_PLIN')
 OR (codmet='EFECTIVO' AND (r.numero_operacion IS NOT NULL OR r.tipo_mime<>'application/pdf' OR r.nombre_archivo NOT LIKE 'DECLARACION-EFECTIVO-PENDIENTE-%'))
 OR (codmet<>'EFECTIVO' AND length(coalesce(btrim(r.numero_operacion),''))<4)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Medio o referencia inválidos.'; END IF;
 SELECT greatest(0,pp.monto_inicial-coalesce((SELECT sum(a.monto_aplicado)
 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago)
 JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=pp.id_plan_pago AND p.id_venta=pp.id_venta
 JOIN public.cfg_estados_pago e USING(id_estado_pago)
 WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo AND t.codigo='INICIAL' AND e.codigo='CONFIRMADO'),0))
 INTO saldo FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
 WHERE pp.id_plan_pago=r.id_plan_pago AND pp.id_venta=r.id_venta AND pp.es_vigente AND ep.codigo='ACTIVO';
 IF saldo IS DISTINCT FROM r.monto OR saldo<=0 THEN RAISE EXCEPTION 'SALDO_CAMBIO|La inicial pendiente cambió.'; END IF;
 IF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 c JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE c.id_venta=r.id_venta AND e.codigo='REGISTRADO')
 THEN RAISE EXCEPTION 'INICIAL_DUPLICADA|Existe un comprobante anterior pendiente.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private' AND o.name=r.clave_archivo
 AND o.archived_at IS NULL AND NOT o.is_delete_marker AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes)
 THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Comprobante privado no disponible.'; END IF;
 INSERT INTO public.ven_ventas_medios_pago(id_venta,id_metodo_pago,numero_operacion,monto_pendiente_revision,tipo_abono,estado_revision,id_usuario_registro,fecha_registro)
 VALUES(r.id_venta,r.id_metodo_pago,r.numero_operacion,r.monto,'INICIAL','PENDIENTE',p_actor,now());
 INSERT INTO public.ven_ventas_comprobantes(id_venta,bucket,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes,estado_revision,fecha_carga)
 VALUES(r.id_venta,'vouchers-ventas-private',r.clave_archivo,r.nombre_archivo,r.tipo_mime,r.tamanio_bytes,'PENDIENTE',now()) RETURNING id_comprobante INTO comp;
 INSERT INTO sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2(id_carga,id_venta,id_comprobante) VALUES(p_carga,r.id_venta,comp);
 RETURN jsonb_build_object('idVenta',r.id_venta,'idComprobante',comp,'reutilizado',false);
END $$;

CREATE OR REPLACE FUNCTION public.sp_fin_conciliar_cobro_venta_v1(p_actor bigint, p_venta bigint, p_cuenta bigint, p_fecha_operacion date, p_referencia character varying DEFAULT NULL::character varying, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_m RECORD; v_comp RECORD; v_rev RECORD; v_cta RECORD;
 v_plan RECORD; v_plan_id BIGINT; v_tipo VARCHAR; v_codigo_categoria VARCHAR; v_metodo VARCHAR;
 v_est_pago INT;v_est_voucher INT;v_est_mov INT;v_categoria BIGINT;
 v_pago BIGINT;v_voucher BIGINT;v_mov BIGINT;v_credito NUMERIC:=0;
 v_ref TEXT:=nullif(btrim(p_referencia),'');
 v_codigo VARCHAR; v_aplicacion JSONB;
 v_inicial_previa numeric:=0; v_inicial_unificada boolean:=false;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(
   public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos de edición de Finanzas.'; END IF;
 IF p_venta IS NULL OR p_venta<=0 OR p_cuenta IS NULL OR p_cuenta<=0
   OR p_fecha_operacion IS NULL OR p_fecha_operacion>(now() AT TIME ZONE 'America/Lima')::date
   OR p_fecha_operacion<DATE '2000-01-01'
   OR length(COALESCE(p_referencia,''))>100
   OR length(COALESCE(p_observaciones,''))>300
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta, fecha o referencia inválida.'; END IF;

 SELECT m.id_venta,m.id_usuario_registro,m.estado_revision,m.id_metodo_pago,
   m.monto_pendiente_revision,m.tipo_abono,m.numero_operacion,
   v.id_reserva,v.id_moneda,v.precio_venta,v.fecha_venta,
   ev.codigo AS estado_venta,mv.codigo AS modalidad
 INTO v_m
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 WHERE m.id_venta=p_venta FOR UPDATE OF m;
 IF NOT FOUND OR v_m.estado_revision<>'APROBADO'
   OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta) OR v_m.monto_pendiente_revision<=0
   OR p_actor=v_m.id_usuario_registro THEN
   RAISE EXCEPTION 'COBRO_NO_APTO|Requiere evidencia aprobada y segregación de funciones.';
 END IF;

 SELECT * INTO v_rev
 FROM public.fin_revisiones_comprobantes_venta_v1 r
 WHERE r.id_venta=p_venta AND r.decision='APROBADO'
 FOR UPDATE;
 IF NOT FOUND OR v_rev.id_pago IS NOT NULL
 THEN RAISE EXCEPTION 'CONCILIACION_DUPLICADA|Revisión inexistente o ya contabilizada.'; END IF;

 SELECT c.* INTO v_comp FROM public.ven_ventas_comprobantes c
 WHERE c.id_venta=p_venta AND c.id_comprobante=v_rev.id_comprobante
 FOR UPDATE;
 IF NOT FOUND OR v_comp.estado_revision<>'APROBADO'
   OR (SELECT COUNT(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta)<>1
   OR NOT EXISTS (
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v_comp.clave_archivo
        AND o.archived_at IS NULL AND o.is_delete_marker=FALSE
        AND lower(COALESCE(o.metadata->>'mimetype',''))=v_comp.tipo_mime
        AND COALESCE((o.metadata->>'size')::BIGINT,0)=v_comp.tamanio_bytes
   )
 THEN RAISE EXCEPTION 'COMPROBANTE_NO_APTO|Evidencia aprobada no verificable o múltiple.'; END IF;

 SELECT c.id_cuenta_financiera,c.codigo AS codigo_cuenta,c.id_moneda,
   c.permite_ingresos,c.activo,c.fecha_cierre,t.codigo AS tipo
 INTO v_cta
 FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera t ON t.id_tipo_cuenta_financiera=c.id_tipo_cuenta_financiera
 WHERE c.id_cuenta_financiera=p_cuenta
 FOR UPDATE OF c;
 IF NOT FOUND OR NOT v_cta.activo OR NOT v_cta.permite_ingresos
   OR v_cta.fecha_cierre IS NOT NULL OR v_cta.id_moneda<>v_m.id_moneda
   OR v_cta.codigo_cuenta ILIKE 'DEMO-%'
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Configure una cuenta receptora real y de la misma moneda.'; END IF;

 SELECT codigo INTO v_metodo FROM public.cfg_metodos_pago WHERE id_metodo_pago=v_m.id_metodo_pago AND activo;
 IF v_metodo IS NULL
   OR (v_metodo IN ('TRANSFERENCIA','DEPOSITO') AND v_cta.tipo<>'BANCO')
   OR (v_metodo='EFECTIVO' AND v_cta.tipo<>'CAJA')
   OR (v_metodo='YAPE_PLIN' AND v_cta.tipo<>'BILLETERA_DIGITAL')
   OR v_metodo='OTRO'
 THEN RAISE EXCEPTION 'METODO_INCOMPATIBLE|El tipo de cuenta no corresponde al medio de cobro.'; END IF;
 IF v_metodo<>'EFECTIVO' AND length(COALESCE(v_ref,''))<4
 THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|Introduzca referencia bancaria verificada.'; END IF;
 -- Serializa referencias iguales entre operaciones diferentes: hasta tener cobros agrupados,
 -- no atribuir una misma transferencia a ventas múltiples.
 IF v_ref IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(
      'FIN_VENTA:'||v_m.id_moneda::text||':'||lower(v_ref),0));
   IF EXISTS (
     SELECT 1 FROM public.pag_pagos p
     JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
     WHERE p.id_moneda=v_m.id_moneda AND lower(btrim(COALESCE(p.numero_operacion,'')))=lower(v_ref)
       AND e.codigo='CONFIRMADO'
   ) THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|Transferencia ya registrada en otra operación.'; END IF;
 END IF;

 -- Los pagos de separación acreditados son independientes de los nuevos cobros.
 IF v_m.modalidad='CONTADO' AND v_m.tipo_abono='CONTADO' THEN
   IF v_m.id_reserva IS NOT NULL THEN
     v_credito:=CASE WHEN v_m.estado_venta='PENDIENTE' THEN sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta,v_m.id_reserva) ELSE public.fn_sep_credito_venta_confirmado_v1(p_venta,v_m.id_reserva) END;
     IF v_credito IS NULL THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero el crédito de separación en una cuenta real.'; END IF;
   END IF;
   IF v_m.monto_pendiente_revision<>ROUND(v_m.precio_venta-v_credito,2)
   THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|Contado y separación no cuadran.'; END IF;
 ELSIF v_m.modalidad='FINANCIADA' AND v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' AND sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta,v_m.id_reserva) IS NULL
   THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero la separación.'; END IF;
   SELECT pp.id_plan_pago,pp.monto_inicial,pp.id_moneda,pp.es_vigente
   INTO v_plan FROM public.pag_planes_pago pp
   WHERE pp.id_venta=p_venta AND pp.es_vigente FOR UPDATE;
   IF NOT FOUND THEN
      RAISE EXCEPTION 'INICIAL_INCONSISTENTE|Plan de financiamiento no encontrado.';
   END IF;
   v_plan_id:=v_plan.id_plan_pago;
   v_inicial_unificada:=v_m.estado_venta='CONTRATADA' AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 x WHERE x.id_venta=p_venta);
   IF v_inicial_unificada THEN
     SELECT coalesce(sum(a.monto_aplicado),0) INTO v_inicial_previa FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago) JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=v_plan_id AND p.id_venta=p_venta JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE a.id_plan_pago=v_plan_id AND a.id_cuota IS NULL AND a.activo AND t.codigo='INICIAL' AND e.codigo='CONFIRMADO';
   END IF;
   IF NOT v_plan.es_vigente OR v_plan.id_moneda<>v_m.id_moneda
     OR v_plan.monto_inicial-v_inicial_previa<>v_m.monto_pendiente_revision
   THEN RAISE EXCEPTION 'INICIAL_INCONSISTENTE|El plan y la inicial no cuadran.'; END IF;
   IF NOT v_inicial_unificada AND (EXISTS (
     SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 c
     WHERE c.id_venta=p_venta AND c.id_pago IS NOT NULL
   ) OR EXISTS (
     SELECT 1 FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     WHERE a.id_plan_pago=v_plan.id_plan_pago AND a.activo AND t.codigo='INICIAL'
   )) THEN RAISE EXCEPTION 'INICIAL_DUPLICADA|Ya hay pagos de inicial por otra vía.'; END IF;
 ELSE
   RAISE EXCEPTION 'MODALIDAD_INCONSISTENTE|Tipo de abono no corresponde con la venta.';
 END IF;

 IF EXISTS (
   SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
   WHERE p.id_venta=p_venta AND p.id_reserva IS NULL AND e.codigo<>'ANULADO'
     AND NOT EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_pago=p.id_pago)
 ) THEN
   RAISE EXCEPTION 'PAGO_PREEXISTENTE|Existe cobro no relacionado a cuotas. Conciliar manualmente.';
 END IF;

 v_codigo_categoria:=CASE WHEN v_m.tipo_abono='CONTADO'
   THEN 'INGRESO_VENTA_LOTE' ELSE 'INGRESO_INICIAL_VENTA' END;
 SELECT cat.id_categoria INTO v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
 WHERE cat.codigo=v_codigo_categoria AND cat.activo AND t.codigo='INGRESO';
 IF v_categoria IS NULL THEN RAISE EXCEPTION 'CATEGORIA_NO_APTA|Categoría de ingreso inexistente.'; END IF;
 SELECT id_estado_pago INTO STRICT v_est_pago FROM public.cfg_estados_pago WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_voucher INTO STRICT v_est_voucher FROM public.cfg_estados_voucher WHERE codigo='APROBADO' AND activo;
 SELECT id_estado_movimiento_financiero INTO STRICT v_est_mov
   FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;

 v_codigo:='PAG-VTA-'||p_venta;
 INSERT INTO public.pag_pagos(
   id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,
   codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro,
   id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   NULL,p_venta,v_plan_id,
   v_est_pago,v_m.id_metodo_pago,v_m.id_moneda,
   v_codigo,v_m.monto_pendiente_revision,
   (p_fecha_operacion::TIMESTAMP AT TIME ZONE 'America/Lima'),v_ref,
   left(COALESCE(p_observaciones,'Cobro de venta validado por Finanzas'),255),
   v_m.id_usuario_registro,p_actor,now()
 ) RETURNING id_pago INTO v_pago;

 INSERT INTO public.pag_vouchers(
   id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
   clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,
   fecha_validacion,id_usuario_validacion,observaciones_validacion,activo
 ) VALUES(
   v_pago,v_est_voucher,'VOU-VTA-'||p_venta,1,v_comp.nombre_archivo,
   v_comp.clave_archivo,v_comp.tipo_mime,v_comp.tamanio_bytes,v_comp.fecha_carga,
   v_m.id_usuario_registro,now(),p_actor,
   'Comprobante original revisado bajo expediente de venta '||p_venta,TRUE
 ) RETURNING id_voucher INTO v_voucher;

 INSERT INTO public.fin_movimientos(
   id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,
   codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,
   id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   v_categoria,p_cuenta,v_est_mov,v_pago,
   'FIN-VTA-'||p_venta,v_m.monto_pendiente_revision,
   (p_fecha_operacion::TIMESTAMP AT TIME ZONE 'America/Lima'),v_ref,
   CASE WHEN v_m.tipo_abono='INICIAL' THEN 'Inicial de lote ' ELSE 'Venta de lote ' END||p_venta,
   left(COALESCE(p_observaciones,'Conciliación de pago aprobado'),500),
   p_actor,p_actor,now()
 ) RETURNING id_movimiento INTO v_mov;

 IF v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' THEN
     v_aplicacion:=sgi_finanzas_privado.sp_fin_aplicar_inicial_precontrato_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,
     v_m.monto_pendiente_revision,'Aplicación de inicial aprobada y conciliada');
   ELSE
     v_aplicacion:=public.sp_fin_aplicar_pago_confirmado_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,
     v_m.monto_pendiente_revision,'Aplicación de inicial aprobada y conciliada');
   END IF;
 END IF;

 UPDATE public.fin_revisiones_comprobantes_venta_v1 SET
   id_pago=v_pago,id_movimiento=v_mov,
   id_usuario_conciliacion=p_actor,fecha_conciliacion=now()
 WHERE id_revision=v_rev.id_revision;

 RETURN jsonb_build_object('estado','CONCILIADO','idVenta',p_venta,
   'idPago',v_pago,'idVoucher',v_voucher,'idMovimiento',v_mov,
   'idAplicacionInicial',v_aplicacion->'idAplicacion','monto',v_m.monto_pendiente_revision,
   'codigoCategoria',v_codigo_categoria);
END $function$;
CREATE OR REPLACE FUNCTION public.sp_fin_ventas_cobros_pendientes_v1(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_busqueda text:=lower(btrim(coalesce(p_busqueda,'')));
 v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(
   public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false
 ) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view para consultar cobros pendientes.'; END IF;
 IF length(v_busqueda)>120 OR p_pagina IS NULL OR p_pagina<1 OR p_pagina>10000
   OR p_tamano IS NULL OR p_tamano<1 OR p_tamano>100
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de cobros pendientes inválidos.'; END IF;

 WITH base AS (
  SELECT
    v.id_venta AS "idVenta",
    v.codigo::text AS "codigoVenta",
    v.fecha_venta AS "fechaVenta",
    l.codigo::text AS "codigoLote",
    ip.nombre::text AS "proyecto",
    nullif(btrim(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno)),'')::text AS "comprador",
    m.tipo_abono::text AS "tipoAbono",
    mp.nombre::text AS "metodoPago",
    m.numero_operacion::text AS "numeroOperacion",
    (SELECT c.fecha_operacion::text FROM sgi_finanzas_privado.fin_iniciales_declaradas_venta_v2 x JOIN public.pag_cargas_voucher_inicial_v1 c USING(id_carga) WHERE x.id_venta=v.id_venta) AS "fechaOperacionDeclarada",
     m.monto_pendiente_revision AS "montoOriginal",
    greatest(0,m.monto_pendiente_revision-COALESCE((
      SELECT sum(d.monto) FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO'
    ),0)) AS "montoPendiente",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idDesglose',d.id_desglose,'idComprobante',d.id_comprobante,
        'monto',d.monto,'numeroOperacion',d.numero_operacion,
        'estado',d.estado,'motivo',d.motivo,
        'idPago',d.id_pago,'idMovimiento',d.id_movimiento,
        'fechaRevision',d.fecha_revision
      ) ORDER BY d.id_desglose)
      FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta
    ),'[]'::jsonb) AS "desgloses",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO') AS "comprobantesConciliados",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='APROBADO') AS "comprobantesAprobados",
    m.estado_revision::text AS "estadoRevision",
    (SELECT MIN(co.id_comprobante) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta) AS "idComprobante",
    (SELECT rev.decision FROM public.fin_revisiones_comprobantes_venta_v1 rev
      WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text AS "ultimaDecision",
    (SELECT LEFT(rev.motivo,250) FROM public.fin_revisiones_comprobantes_venta_v1 rev
      WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text AS "observacion",
    ev.codigo::text AS "estadoVenta",
    con.codigo::text AS "codigoContrato",
    con.estado::text AS "estadoContrato",
    COALESCE((SELECT count(*) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta),0)::integer AS "comprobantes",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idComprobante',c.id_comprobante,'nombreArchivo',c.nombre_archivo,
        'estadoRevision',c.estado_revision,'tipoMime',c.tipo_mime,
        'tamanioBytes',c.tamanio_bytes) ORDER BY c.id_comprobante)
      FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v.id_venta
    ),'[]'::jsonb) AS "archivos"
  FROM public.ven_ventas_medios_pago m
  JOIN public.ven_ventas v ON v.id_venta=m.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=m.id_metodo_pago
  LEFT JOIN LATERAL (
    SELECT ct.codigo, ec.codigo AS estado
    FROM public.ven_contratos ct
    JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
    WHERE ct.id_venta=v.id_venta
    ORDER BY ct.id_contrato DESC LIMIT 1
  ) con ON true
  LEFT JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular
  LEFT JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
  LEFT JOIN public.core_personas cp ON cp.id_persona=cl.id_persona
  WHERE m.estado_revision IN ('PENDIENTE','APROBADO')
    AND NOT EXISTS (SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rev
      WHERE rev.id_venta=v.id_venta AND rev.id_pago IS NOT NULL)
    AND (NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta)
      OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
        WHERE d.id_venta=v.id_venta AND d.estado<>'CONCILIADO'))
    AND (v_busqueda='' OR lower(v.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(l.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(ip.nombre) LIKE '%'||v_busqueda||'%'
      OR lower(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno))
         LIKE '%'||v_busqueda||'%')
 ),
 pagina AS (
   SELECT * FROM base ORDER BY "idVenta" DESC
   LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
 )
 SELECT jsonb_build_object(
   'total',(SELECT count(*) FROM base),
   'montoPendiente',(SELECT coalesce(sum("montoPendiente"),0) FROM base),
   'porVerificar',(SELECT count(*) FROM base WHERE "estadoRevision"='PENDIENTE'),
   'porConciliar',(SELECT count(*) FROM base WHERE "estadoRevision"='APROBADO'
      OR "comprobantesAprobados">0),
   'pagina',p_pagina,
   'tamano',p_tamano,
   'paginas',greatest(1,ceil((SELECT count(*) FROM base)::numeric/p_tamano)::int),
   'items',(SELECT coalesce(jsonb_agg(to_jsonb(pg) ORDER BY pg."idVenta" DESC),'[]'::jsonb) FROM pagina pg),
   'requiereAprobacionYConciliacion',true
 ) INTO v_resultado;
 RETURN v_resultado;
END $function$;

-- Se cierran los tres puntos de alta del flujo anterior; las revisiones y registros históricos se conservan.
REVOKE ALL ON FUNCTION public.sp_fin_opciones_registro_inicial_v1(bigint,varchar,integer),
 public.sp_fin_preparar_carga_voucher_inicial_v1(bigint,bigint,bigint,numeric,integer,date,varchar,varchar,varchar,bigint),
 public.sp_fin_registrar_voucher_inicial_pendiente_v1(bigint,uuid) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_opciones_inicial_venta_v2(bigint,varchar,integer),
 sgi_finanzas_privado.sp_fin_preparar_inicial_venta_v2(bigint,bigint,bigint,numeric,integer,date,varchar,varchar,varchar,bigint),
 sgi_finanzas_privado.sp_fin_registrar_inicial_venta_v2(bigint,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_opciones_inicial_venta_v2(bigint,varchar,integer),
 sgi_finanzas_privado.sp_fin_preparar_inicial_venta_v2(bigint,bigint,bigint,numeric,integer,date,varchar,varchar,varchar,bigint),
 sgi_finanzas_privado.sp_fin_registrar_inicial_venta_v2(bigint,uuid) TO sigi_app_user,sgi_backend_user;
COMMIT;