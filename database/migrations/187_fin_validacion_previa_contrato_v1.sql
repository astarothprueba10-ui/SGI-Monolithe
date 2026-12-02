-- 187: validación financiera antes de contrato. Requiere 186. No modifica filas históricas.
BEGIN;
-- Se conserva el expediente técnico de venta/contrato en PENDIENTE; no constituye firma.
-- Una conciliación real exige un movimiento confirmado del mismo monto y moneda.
CREATE FUNCTION sgi_finanzas_privado.fn_fin_ingreso_real_v1(p_pago bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
 SELECT EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago)
 JOIN public.fin_movimientos m ON m.id_pago=p.id_pago
 JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
 JOIN public.fin_cuentas_financieras c USING(id_cuenta_financiera)
 JOIN public.fin_categorias cat ON cat.id_categoria=m.id_categoria
 JOIN public.cfg_tipos_movimiento_financiero tm ON tm.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
 WHERE tm.codigo='INGRESO' AND p.id_pago=p_pago AND ep.codigo='CONFIRMADO' AND em.codigo='CONFIRMADO'
 AND m.monto=p.monto AND c.id_moneda=p.id_moneda AND c.codigo NOT ILIKE 'DEMO-%'
 AND EXISTS(SELECT 1 FROM public.pag_vouchers v JOIN public.cfg_estados_voucher e USING(id_estado_voucher)
 WHERE v.id_pago=p.id_pago AND v.activo AND e.codigo='APROBADO'))
$fn$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta bigint,p_reserva bigint)
RETURNS numeric LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE total numeric; esperado numeric;
BEGIN
 IF p_reserva IS NULL THEN RETURN 0; END IF;
 SELECT monto_reserva INTO esperado FROM public.ven_reservas WHERE id_reserva=p_reserva;
 IF esperado IS NULL OR esperado<=0 THEN RETURN NULL; END IF;
 IF EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 WHERE id_reserva=p_reserva) THEN
  total:=public.fn_sep_grupo_credito_reserva_v1(p_reserva,p_venta);
  IF EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_reserva=p_reserva
     AND NOT sgi_finanzas_privado.fn_fin_ingreso_real_v1(d.id_pago)) THEN RETURN NULL; END IF;
 ELSE
  SELECT coalesce(sum(pg.monto),0) INTO total FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago)
  WHERE pg.id_reserva=p_reserva AND ep.codigo='CONFIRMADO'
    AND (pg.id_venta IS NULL OR pg.id_venta=p_venta)
    AND sgi_finanzas_privado.fn_fin_ingreso_real_v1(pg.id_pago);
 END IF;
 IF total IS DISTINCT FROM esperado THEN RETURN NULL; END IF;
 RETURN total;
END $fn$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
 SELECT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta)
 JOIN public.ven_contratos c USING(id_venta) JOIN public.cfg_estados_contrato ec USING(id_estado_contrato)
 WHERE v.id_venta=p_venta AND ((ev.codigo='PENDIENTE' AND ec.codigo='PENDIENTE_FIRMA' AND c.fecha_firma IS NULL)
 OR (ev.codigo='CONTRATADA' AND ec.codigo='VIGENTE' AND c.fecha_firma IS NOT NULL)))
$fn$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(p_venta bigint)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE v record; plan record; credito numeric; objetivo numeric; confirmado numeric; aplicado numeric; documentos int;
BEGIN
 SELECT ve.id_reserva,ve.precio_venta,ve.id_moneda,mo.codigo modalidad,m.monto_pendiente_revision,m.estado_revision,m.tipo_abono
 INTO v FROM public.ven_ventas ve JOIN public.cfg_modalidades_venta mo USING(id_modalidad_venta)
 JOIN public.ven_ventas_medios_pago m USING(id_venta) WHERE ve.id_venta=p_venta;
 IF NOT FOUND THEN RETURN false; END IF;
 credito:=sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(p_venta,v.id_reserva);
 IF credito IS NULL THEN RETURN false; END IF;
 IF v.modalidad='CONTADO' AND v.tipo_abono='CONTADO' THEN objetivo:=round(v.precio_venta-credito,2);
 ELSIF v.modalidad='FINANCIADA' AND v.tipo_abono='INICIAL' THEN
  SELECT pp.id_plan_pago,pp.monto_inicial,pp.monto_reserva_aplicada,pp.id_moneda,pp.monto_venta,pp.capital_financiado
   INTO plan FROM public.pag_planes_pago pp JOIN public.cfg_estados_plan_pago e USING(id_estado_plan_pago)
   WHERE pp.id_venta=p_venta AND pp.es_vigente AND e.codigo='PENDIENTE';
  IF NOT FOUND OR plan.monto_reserva_aplicada IS DISTINCT FROM credito OR plan.id_moneda IS DISTINCT FROM v.id_moneda
    OR plan.monto_venta IS DISTINCT FROM v.precio_venta OR plan.capital_financiado IS DISTINCT FROM round(v.precio_venta-credito-plan.monto_inicial,2)
  THEN RETURN false; END IF;
  objetivo:=plan.monto_inicial;
 ELSE RETURN false; END IF;
 IF objetivo IS NULL OR objetivo<0 OR objetivo IS DISTINCT FROM v.monto_pendiente_revision THEN RETURN false; END IF;
 SELECT count(*) INTO documentos FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta;
 IF objetivo=0 THEN RETURN credito>0 AND documentos=0; END IF;
 IF v.estado_revision IS DISTINCT FROM 'APROBADO' OR documentos=0 THEN RETURN false; END IF;
 -- Solo pagos enlazados al comprobante original mediante la revisión o el desglose.
 WITH enlaces AS (
 SELECT id_pago,id_comprobante FROM public.fin_revisiones_comprobantes_venta_v1
 WHERE id_venta=p_venta AND decision='APROBADO' AND id_pago IS NOT NULL
 UNION SELECT id_pago,id_comprobante FROM public.fin_ventas_desglose_comprobantes_v1
 WHERE id_venta=p_venta AND estado='CONCILIADO' AND id_pago IS NOT NULL
 ), validos AS (
 SELECT DISTINCT p.id_pago,p.monto FROM enlaces e JOIN public.pag_pagos p USING(id_pago)
 JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=e.id_comprobante AND c.id_venta=p_venta
 WHERE p.id_venta=p_venta AND p.id_reserva IS NULL AND p.id_moneda=v.id_moneda
 AND c.estado_revision='APROBADO' AND sgi_finanzas_privado.fn_fin_ingreso_real_v1(p.id_pago)
 AND public.fn_fin_voucher_privado_disponible_v1(p.id_pago)
 )
 SELECT coalesce(sum(monto),0) INTO confirmado FROM validos;
 IF confirmado IS DISTINCT FROM objetivo THEN RETURN false; END IF;
 IF EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes c WHERE c.id_venta=p_venta AND (
 c.estado_revision<>'APROBADO' OR NOT EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 r
 WHERE r.id_venta=p_venta AND r.id_comprobante=c.id_comprobante AND r.decision='APROBADO' AND r.id_pago IS NOT NULL
 AND sgi_finanzas_privado.fn_fin_ingreso_real_v1(r.id_pago))
 AND NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=p_venta
 AND d.id_comprobante=c.id_comprobante AND d.estado='CONCILIADO' AND d.id_pago IS NOT NULL
 AND sgi_finanzas_privado.fn_fin_ingreso_real_v1(d.id_pago)))) THEN RETURN false; END IF;
 IF v.modalidad='FINANCIADA' THEN
  SELECT coalesce(sum(a.monto_aplicado),0) INTO aplicado FROM public.pag_aplicaciones_pago a
  JOIN public.cfg_tipos_aplicacion_pago t USING(id_tipo_aplicacion_pago) JOIN public.pag_pagos pg USING(id_pago)
  WHERE a.id_plan_pago=plan.id_plan_pago AND a.activo AND t.codigo='INICIAL' AND pg.id_venta=p_venta
   AND pg.id_reserva IS NULL AND sgi_finanzas_privado.fn_fin_ingreso_real_v1(pg.id_pago);
  IF aplicado IS DISTINCT FROM objetivo THEN RETURN false; END IF;
 END IF;
 RETURN true;
END $fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_ingreso_real_v1(bigint),
 sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(bigint,bigint),
 sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(bigint),
 sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(bigint)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_aplicar_inicial_precontrato_v1(p_actor bigint, p_solicitud uuid, p_id_pago bigint, p_tipo character varying, p_id_cuota bigint, p_monto numeric, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 r record;
 v_plan bigint;v_cuota bigint;v_tipo_id integer;v_aplicacion bigint;
 v_aplicado numeric;v_saldo numeric;v_pago_disponible numeric;
 v_obra public.pag_imputaciones_operaciones_v1%ROWTYPE;
 v_estado varchar;v_observaciones varchar:=nullif(btrim(p_observaciones),'');
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.view'::varchar),false)
    OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view y finance.edit.'; END IF;
 IF p_solicitud IS NULL OR p_id_pago IS NULL OR p_id_pago<=0
   OR p_tipo NOT IN ('CUOTA','INICIAL') OR p_tipo IS NULL
   OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
   OR (p_tipo='CUOTA' AND (p_id_cuota IS NULL OR p_id_cuota<=0))
   OR (p_tipo='INICIAL' AND p_id_cuota IS NOT NULL)
   OR length(coalesce(p_observaciones,''))>255
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Solicitud de imputación inválida.'; END IF;
 SELECT * INTO v_obra FROM public.pag_imputaciones_operaciones_v1
 WHERE id_solicitud=p_solicitud;
 IF FOUND THEN
   IF v_obra.id_actor=p_actor AND v_obra.id_pago=p_id_pago
      AND v_obra.tipo=p_tipo AND v_obra.id_cuota IS NOT DISTINCT FROM p_id_cuota
      AND v_obra.monto=p_monto AND v_obra.observaciones IS NOT DISTINCT FROM v_observaciones
   THEN RETURN jsonb_build_object('idAplicacion',v_obra.id_aplicacion_pago,
     'idPago',v_obra.id_pago,'montoAplicado',v_obra.monto,'tipo',v_obra.tipo,
     'reutilizado',true,'activo',(SELECT activo FROM public.pag_aplicaciones_pago
       WHERE id_aplicacion_pago=v_obra.id_aplicacion_pago));
   END IF;
   RAISE EXCEPTION 'SOLICITUD_DUPLICADA|El identificador pertenece a otra operación.'; END IF;

 SELECT id_plan_pago INTO v_plan FROM public.pag_pagos
 WHERE id_pago=p_id_pago;
 IF v_plan IS NULL THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Pago sin plan de financiamiento.'; END IF;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=v_plan FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Plan no disponible.'; END IF;
 IF p_id_cuota IS NOT NULL THEN
   PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=p_id_cuota AND id_plan_pago=v_plan FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|La cuota no corresponde al plan.'; END IF;
 END IF;
 SELECT p.id_pago,p.id_venta,p.id_plan_pago,p.id_moneda,p.id_reserva,
     p.monto,ep.codigo AS estado_pago,pp.monto_inicial,pp.es_vigente,
     epp.codigo estado_plan,c.id_cuota AS cuota_origen,c.id_carga
 INTO r FROM public.pag_pagos p
 JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=p.id_plan_pago AND pp.id_venta=p.id_venta
     AND pp.id_moneda=p.id_moneda
 JOIN public.cfg_estados_plan_pago epp ON epp.id_estado_plan_pago=pp.id_estado_plan_pago
 LEFT JOIN public.pag_cargas_voucher_cuota c ON c.id_pago=p.id_pago
 WHERE p.id_pago=p_id_pago FOR UPDATE OF p;
 IF NOT FOUND OR r.id_reserva IS NOT NULL OR r.estado_pago<>'CONFIRMADO'
   OR NOT r.es_vigente OR r.estado_plan<>'PENDIENTE' OR p_tipo<>'INICIAL'
   OR NOT EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato e ON e.id_estado_contrato=ct.id_estado_contrato
      JOIN public.ven_ventas ve ON ve.id_venta=ct.id_venta JOIN public.cfg_estados_venta ev USING(id_estado_venta)
      WHERE ct.id_venta=r.id_venta AND e.codigo='PENDIENTE_FIRMA' AND ct.fecha_firma IS NULL AND ev.codigo='PENDIENTE')
   OR NOT sgi_finanzas_privado.fn_fin_ingreso_real_v1(p_id_pago)
   OR NOT EXISTS(SELECT 1 FROM public.pag_vouchers vv
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vv.id_estado_voucher
         AND ev.codigo='APROBADO'
      WHERE vv.id_pago=r.id_pago AND vv.activo)
 THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Pago no confirmado o contrato no vigente.'; END IF;

 IF NOT public.fn_fin_voucher_privado_disponible_v1(p_id_pago) THEN
   RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|El pago confirmado carece de evidencia privada vigente.';
 END IF;

 IF p_tipo='CUOTA' THEN
   IF r.cuota_origen IS NULL OR r.cuota_origen<>p_id_cuota
      OR NOT EXISTS(SELECT 1 FROM public.pag_vouchers_cuota_revisiones rv
         WHERE rv.id_pago=r.id_pago AND rv.decision='APROBAR')
      OR EXISTS(SELECT 1 FROM public.pag_cuotas q
        JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=q.id_estado_cuota
        WHERE q.id_cuota=p_id_cuota AND ec.codigo='ANULADA')
   THEN RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|El comprobante no está aprobado para esa cuota.'; END IF;
   v_saldo:=public.fn_fin_saldo_cuota_confirmado_v1(p_id_cuota);
 ELSE
   -- INICIAL: solo pagos confirmados NO vinculados a una cuota.
   -- Nunca se reutiliza una separación, ni el pago de una cuota.
   IF r.id_carga IS NOT NULL OR EXISTS(
     SELECT 1 FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     WHERE a.id_pago=p_id_pago AND a.activo AND t.codigo<>'INICIAL'
   ) THEN RAISE EXCEPTION 'DESTINO_INVALIDO|Pago vinculado a cuotas u otro concepto.'; END IF;
   v_saldo:=greatest(0,r.monto_inicial-coalesce(
     (SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a
       JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
         AND t.codigo='INICIAL'
       JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=r.id_plan_pago
       JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago AND e.codigo='CONFIRMADO'
       WHERE a.id_plan_pago=r.id_plan_pago AND a.id_cuota IS NULL AND a.activo),0));
 END IF;
 SELECT coalesce(sum(a.monto_aplicado),0) INTO v_aplicado
 FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p_id_pago AND a.activo;
 v_pago_disponible:=round(r.monto-v_aplicado,2);
 IF v_pago_disponible<=0 OR p_monto>v_pago_disponible
   OR v_saldo IS NULL OR v_saldo<=0 OR p_monto>v_saldo
 THEN RAISE EXCEPTION 'MONTO_NO_DISPONIBLE|Importe excede el pago o saldo del destino.'; END IF;
 SELECT id_tipo_aplicacion_pago INTO STRICT v_tipo_id
 FROM public.cfg_tipos_aplicacion_pago WHERE codigo=p_tipo AND activo=true;
 INSERT INTO public.pag_aplicaciones_pago(
   id_pago,id_tipo_aplicacion_pago,id_plan_pago,
   id_cuota,monto_aplicado,id_usuario_aplicacion,observaciones,activo)
 VALUES(p_id_pago,v_tipo_id,v_plan,p_id_cuota,p_monto,p_actor,v_observaciones,true)
 RETURNING id_aplicacion_pago INTO v_aplicacion;
 INSERT INTO public.pag_imputaciones_operaciones_v1(
   id_solicitud,id_aplicacion_pago,id_pago,id_plan_pago,id_cuota,
   tipo,monto,observaciones,id_actor)
 VALUES(p_solicitud,v_aplicacion,p_id_pago,v_plan,p_id_cuota,
   p_tipo,p_monto,v_observaciones,p_actor);
 RETURN jsonb_build_object('idAplicacion',v_aplicacion,'idPago',p_id_pago,
   'tipo',p_tipo,'idCuota',p_id_cuota,'montoAplicado',p_monto,
   'saldoPagoRestante',v_pago_disponible-p_monto,
   'saldoDestinoRestante',v_saldo-p_monto,
   'reutilizado',false,'activo',true);
END;
$function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_aplicar_inicial_precontrato_v1(bigint,uuid,bigint,varchar,bigint,numeric,varchar) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.sp_fin_revisar_comprobante_venta_v1(p_actor bigint, p_venta bigint, p_comprobante bigint, p_aprobar boolean, p_motivo character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_m RECORD; v_c RECORD; v_revision BIGINT;
 v_motivo TEXT:=nullif(btrim(p_motivo),'');
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
    OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos de Finanzas para revisar evidencias.'; END IF;
 IF p_venta IS NULL OR p_venta<=0 OR p_comprobante IS NULL OR p_comprobante<=0
    OR p_aprobar IS NULL OR length(COALESCE(p_motivo,''))>500
    OR (p_aprobar AND v_motivo IS NOT NULL)
    OR (NOT p_aprobar AND length(COALESCE(v_motivo,''))<10)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Indique la decisión, comprobante y motivo de observación.'; END IF;

 SELECT m.id_venta,m.estado_revision,m.id_usuario_registro,m.monto_pendiente_revision,
   v.id_lote,v.id_reserva,ev.codigo AS estado_venta
 INTO v_m FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 WHERE m.id_venta=p_venta
 FOR UPDATE OF m;
 IF NOT FOUND OR v_m.estado_revision<>'PENDIENTE' THEN
    RAISE EXCEPTION 'REVISION_CERRADA|Cobro no pendiente o inexistente.';
 END IF;
 IF p_actor=v_m.id_usuario_registro THEN
    RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|El registrador no puede validar su comprobante.';
 END IF;
 SELECT c.* INTO v_c
 FROM public.ven_ventas_comprobantes c
 WHERE c.id_venta=p_venta AND c.id_comprobante=p_comprobante
 FOR UPDATE OF c;
 IF NOT FOUND OR v_c.estado_revision<>'PENDIENTE' THEN
    RAISE EXCEPTION 'COMPROBANTE_NO_APTO|La evidencia no pertenece a la venta o ya fue revisada.';
 END IF;
 IF p_aprobar THEN
   IF NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta)
       OR v_m.monto_pendiente_revision<=0
   THEN RAISE EXCEPTION 'VENTA_NO_APTA|La solicitud no está disponible para revisión financiera.'; END IF;
   IF (SELECT count(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta)<>1
   THEN RAISE EXCEPTION 'EVIDENCIA_NO_DESGLOSADA|Varios comprobantes requieren desglose por importe antes de aprobar.'; END IF;
   IF NOT EXISTS(
     SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private'
       AND o.name=v_c.clave_archivo AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND lower(coalesce(o.metadata->>'mimetype',''))=v_c.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v_c.tamanio_bytes
       AND v_c.tamanio_bytes BETWEEN 1 AND 5242880
   ) THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|Comprobante privado no disponible o distinto.'; END IF;
   UPDATE public.ven_ventas_comprobantes
     SET estado_revision='APROBADO' WHERE id_comprobante=p_comprobante;
   UPDATE public.ven_ventas_medios_pago
     SET estado_revision='APROBADO' WHERE id_venta=p_venta;
 END IF;
 INSERT INTO public.fin_revisiones_comprobantes_venta_v1(
   id_venta,id_comprobante,id_revisor,decision,motivo
 ) VALUES (p_venta,p_comprobante,p_actor,CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'OBSERVADO' END,v_motivo)
 RETURNING id_revision INTO v_revision;
 RETURN jsonb_build_object(
   'idRevision',v_revision,'idVenta',p_venta,'idComprobante',p_comprobante,
   'decision',CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'OBSERVADO' END,
   'estadoCobro',CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'PENDIENTE' END,
   'dineroConfirmado',FALSE,'requiereConciliacion',p_aprobar
 );
END $function$;

CREATE OR REPLACE FUNCTION public.sp_fin_configurar_desglose_venta_v1(p_actor bigint, p_venta bigint, p_detalles jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_m RECORD;v_item JSONB;v_id_comprobante BIGINT;v_monto NUMERIC;
 v_monto_text TEXT;v_ref TEXT;v_estado_doc VARCHAR;
 v_cantidad INT;v_total NUMERIC:=0;v_vistos BIGINT[]:='{}'::BIGINT[];
 v_metodo VARCHAR;v_historico JSONB;v_result JSONB;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos financieros.'; END IF;
 IF p_venta IS NULL OR p_venta<=0 OR jsonb_typeof(p_detalles)<>'array'
   OR length(p_detalles::text)>12000 THEN
   RAISE EXCEPTION 'DATOS_INVALIDOS|Detalle de comprobantes inválido.'; END IF;
 v_cantidad:=jsonb_array_length(p_detalles);
 IF v_cantidad NOT BETWEEN 2 AND 8
 THEN RAISE EXCEPTION 'ARCHIVOS_INVALIDOS|Se requiere de 2 a 8 comprobantes.'; END IF;

 SELECT m.id_venta,m.estado_revision,m.monto_pendiente_revision,
   m.id_usuario_registro,met.codigo AS metodo,ev.codigo AS venta_estado
 INTO v_m FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 JOIN public.cfg_metodos_pago met ON met.id_metodo_pago=m.id_metodo_pago
 WHERE m.id_venta=p_venta FOR UPDATE OF m;
 IF NOT FOUND OR v_m.estado_revision<>'PENDIENTE' OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta) THEN RAISE EXCEPTION 'VENTA_NO_APTA|La solicitud debe estar pendiente de revisión.'; END IF;
 IF p_actor=v_m.id_usuario_registro THEN
   RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|El vendedor no puede desglosar el cobro.'; END IF;
 IF (SELECT count(*) FROM public.ven_ventas_comprobantes c WHERE c.id_venta=p_venta)<>v_cantidad
 THEN RAISE EXCEPTION 'CANTIDAD_INCORRECTA|Debe incluir exactamente todos los comprobantes de la venta.'; END IF;
 IF EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 r
   WHERE r.id_venta=p_venta AND r.decision='APROBADO')
 THEN RAISE EXCEPTION 'REVISION_EXISTENTE|Ya hay una aprobación del flujo individual.'; END IF;

 SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.id_desglose),'[]'::jsonb)
 INTO v_historico FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=p_venta;
 IF EXISTS(
   SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
   WHERE d.id_venta=p_venta AND d.estado IN('APROBADO','CONCILIADO')
 ) THEN RAISE EXCEPTION 'DESGLOSE_CERRADO|Ya existen aprobaciones o conciliaciones; no se puede modificar el desglose.'; END IF;

 SELECT jsonb_agg(z.id_comprobante) INTO v_historico
 FROM public.fin_ventas_desglose_comprobantes_v1 z WHERE z.id_venta=p_venta;
 IF v_historico IS NOT NULL THEN
   INSERT INTO public.fin_ventas_desglose_eventos_v1(
     id_venta,id_actor,accion,datos
   ) SELECT p_venta,p_actor,'REEMPLAZAR_DESGLOSE',
     COALESCE(jsonb_agg(to_jsonb(x) ORDER BY x.id_desglose),'[]'::jsonb)
   FROM public.fin_ventas_desglose_comprobantes_v1 x WHERE x.id_venta=p_venta;
   DELETE FROM public.fin_ventas_desglose_comprobantes_v1 WHERE id_venta=p_venta;
 END IF;

 FOR v_item IN SELECT value FROM jsonb_array_elements(p_detalles) LOOP
   IF jsonb_typeof(v_item)<>'object'
     OR COALESCE(v_item->>'idComprobante','') !~ '^[1-9][0-9]{0,17}$'
   THEN RAISE EXCEPTION 'DOCUMENTO_INVALIDO|Identificador del comprobante inválido.'; END IF;
   v_id_comprobante:=(v_item->>'idComprobante')::BIGINT;
   IF v_id_comprobante=ANY(v_vistos)
   THEN RAISE EXCEPTION 'DOCUMENTO_DUPLICADO|No repita el mismo comprobante.'; END IF;
   v_vistos:=array_append(v_vistos,v_id_comprobante);
   v_monto_text:=COALESCE(v_item->>'monto','');
   IF v_monto_text !~ '^[0-9]{1,12}(\.[0-9]{1,2})?$'
   THEN RAISE EXCEPTION 'MONTO_INVALIDO|Indique importes en soles con máximo dos decimales.'; END IF;
   v_monto:=v_monto_text::NUMERIC;
   IF v_monto<=0 OR v_monto>v_m.monto_pendiente_revision
   THEN RAISE EXCEPTION 'MONTO_INVALIDO|Importe positivo y no mayor al total pendiente.'; END IF;
   v_total:=v_total+v_monto;
   v_ref:=NULLIF(btrim(COALESCE(v_item->>'numeroOperacion','')),'');
   IF length(COALESCE(v_ref,''))>100
      OR (v_m.metodo<>'EFECTIVO' AND (
       v_ref IS NULL OR v_ref !~ '^[A-Za-z0-9][A-Za-z0-9_./: -]{3,99}$'))
   THEN RAISE EXCEPTION 'REFERENCIA_INVALIDA|Cada transferencia requiere su propia referencia.'; END IF;
   SELECT c.estado_revision INTO v_estado_doc FROM public.ven_ventas_comprobantes c
   WHERE c.id_venta=p_venta AND c.id_comprobante=v_id_comprobante FOR UPDATE;
   IF NOT FOUND OR v_estado_doc<>'PENDIENTE'
   THEN RAISE EXCEPTION 'DOCUMENTO_NO_APTO|Comprobante ajeno o ya revisado.'; END IF;
   INSERT INTO public.fin_ventas_desglose_comprobantes_v1(
     id_venta,id_comprobante,monto,numero_operacion,id_registrador
   ) VALUES(p_venta,v_id_comprobante,v_monto,v_ref,p_actor);
 END LOOP;
 IF v_total<>v_m.monto_pendiente_revision
 THEN RAISE EXCEPTION 'SUMA_INCORRECTA|El desglose debe coincidir con el importe exacto pendiente de revisión.'; END IF;
 INSERT INTO public.fin_ventas_desglose_eventos_v1(
   id_venta,id_actor,accion,datos
 ) VALUES(p_venta,p_actor,'CREAR_DESGLOSE',p_detalles);

 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'idDesglose',d.id_desglose,'idComprobante',d.id_comprobante,
  'monto',d.monto,'numeroOperacion',d.numero_operacion,
  'estado',d.estado) ORDER BY d.id_desglose),'[]'::jsonb)
 INTO v_result FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=p_venta;
 RETURN jsonb_build_object('idVenta',p_venta,'totalDesglosado',v_total,
  'cantidad',v_cantidad,'items',v_result,'dineroConfirmado',FALSE);
END $function$;

CREATE OR REPLACE FUNCTION public.sp_fin_revisar_desglose_venta_v1(p_actor bigint, p_desglose bigint, p_aprobar boolean, p_motivo character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_d RECORD;v_m RECORD;v_c RECORD;v_venta BIGINT;
 v_motivo TEXT:=nullif(btrim(p_motivo),'');
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.edit para revisar un desglose.'; END IF;
 IF p_desglose IS NULL OR p_desglose<=0 OR p_aprobar IS NULL
   OR length(COALESCE(p_motivo,''))>500
   OR (p_aprobar AND v_motivo IS NOT NULL)
   OR (NOT p_aprobar AND length(COALESCE(v_motivo,''))<10)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Decisión o motivo de revisión inválidos.'; END IF;
 SELECT d.id_venta INTO v_venta FROM public.fin_ventas_desglose_comprobantes_v1 d
 WHERE d.id_desglose=p_desglose;
 IF NOT FOUND THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|El comprobante no existe.'; END IF;
 -- Orden de bloqueo idéntico a configuración y conciliación: primero medio de venta.
 PERFORM 1 FROM public.ven_ventas_medios_pago m WHERE m.id_venta=v_venta FOR UPDATE;
 SELECT d.* INTO v_d FROM public.fin_ventas_desglose_comprobantes_v1 d
 WHERE d.id_desglose=p_desglose FOR UPDATE;
 IF NOT FOUND OR v_d.estado<>'PENDIENTE'
 THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|El comprobante no está pendiente.'; END IF;
 SELECT m.id_usuario_registro,m.estado_revision,v.id_moneda,ev.codigo AS estado_venta
 INTO v_m FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 WHERE m.id_venta=v_d.id_venta FOR UPDATE OF m;
 IF NOT FOUND OR v_m.estado_revision<>'PENDIENTE'
   OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v_d.id_venta)
 THEN RAISE EXCEPTION 'VENTA_NO_APTA|Contrato no vigente o cobro no disponible.'; END IF;
 IF p_actor=v_m.id_usuario_registro OR p_actor=v_d.id_registrador
 THEN RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|Debe revisar un usuario distinto del vendedor y del configurador.'; END IF;
 SELECT c.* INTO v_c FROM public.ven_ventas_comprobantes c
 WHERE c.id_comprobante=v_d.id_comprobante AND c.id_venta=v_d.id_venta FOR UPDATE;
 IF NOT FOUND OR v_c.estado_revision<>'PENDIENTE'
 THEN RAISE EXCEPTION 'DOCUMENTO_NO_APTO|Comprobante no disponible o ya revisado.'; END IF;
 IF p_aprobar THEN
   IF NOT EXISTS(
      SELECT 1 FROM storage.objects o
      WHERE o.bucket_id='vouchers-ventas-private'
        AND o.name=v_c.clave_archivo AND o.archived_at IS NULL AND o.is_delete_marker=FALSE
        AND lower(coalesce(o.metadata->>'mimetype',''))=v_c.tipo_mime
        AND coalesce((o.metadata->>'size')::BIGINT,0)=v_c.tamanio_bytes
    ) THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|No existe el archivo original.'; END IF;
 END IF;
 UPDATE public.fin_ventas_desglose_comprobantes_v1
 SET estado=CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'OBSERVADO' END,
   id_revisor=p_actor,fecha_revision=now(),motivo=v_motivo
 WHERE id_desglose=p_desglose;
 IF p_aprobar THEN UPDATE public.ven_ventas_comprobantes
   SET estado_revision='APROBADO' WHERE id_comprobante=v_c.id_comprobante; END IF;
 INSERT INTO public.fin_ventas_desglose_eventos_v1(
   id_venta,id_comprobante,id_actor,accion,datos
 ) VALUES(v_d.id_venta,v_d.id_comprobante,p_actor,
   CASE WHEN p_aprobar THEN 'APROBAR_EVIDENCIA' ELSE 'OBSERVAR_EVIDENCIA' END,
   jsonb_build_object('idDesglose',p_desglose,'monto',v_d.monto,
    'referencia',v_d.numero_operacion,'motivo',v_motivo));
 RETURN jsonb_build_object('idVenta',v_d.id_venta,'idDesglose',p_desglose,
  'estado',CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'OBSERVADO' END,
  'dineroConfirmado',FALSE);
END $function$;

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
   IF NOT v_plan.es_vigente OR v_plan.id_moneda<>v_m.id_moneda
     OR v_plan.monto_inicial<>v_m.monto_pendiente_revision
   THEN RAISE EXCEPTION 'INICIAL_INCONSISTENTE|El plan y la inicial no cuadran.'; END IF;
   IF EXISTS (
     SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 c
     WHERE c.id_venta=p_venta AND c.id_pago IS NOT NULL
   ) OR EXISTS (
     SELECT 1 FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     WHERE a.id_plan_pago=v_plan.id_plan_pago AND a.activo AND t.codigo='INICIAL'
   ) THEN RAISE EXCEPTION 'INICIAL_DUPLICADA|Ya hay pagos de inicial por otra vía.'; END IF;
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

CREATE OR REPLACE FUNCTION public.sp_fin_conciliar_desglose_venta_v1(p_actor bigint, p_desglose bigint, p_cuenta bigint, p_fecha date, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_d RECORD;v_m RECORD;v_doc RECORD;v_cuenta RECORD;v_plan RECORD;
 v_plan_id BIGINT;v_ref TEXT;v_metodo VARCHAR;v_categoria BIGINT;
 v_est_pago INT;v_est_voucher INT;v_est_mov INT;
 v_pago BIGINT;v_voucher BIGINT;v_mov BIGINT;v_aplicacion JSONB;
 v_codigo_categoria VARCHAR;v_saldo INTEGER;v_count INTEGER;
 v_reserva NUMERIC:=0;v_inicial NUMERIC:=0;
BEGIN
 IF p_actor IS NULL
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
   OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.edit para conciliar.'; END IF;
 IF p_desglose IS NULL OR p_desglose<=0 OR p_cuenta IS NULL OR p_cuenta<=0
   OR p_fecha IS NULL OR p_fecha<DATE '2000-01-01'
   OR p_fecha>(now() AT TIME ZONE 'America/Lima')::DATE
   OR length(coalesce(p_observaciones,''))>300
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Fecha o cuenta receptora inválidas.'; END IF;

 -- Mantener el mismo orden de bloqueos que el procedimiento de desglose.
 SELECT d.id_venta INTO v_d FROM public.fin_ventas_desglose_comprobantes_v1 d
 WHERE d.id_desglose=p_desglose;
 IF NOT FOUND THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|Comprobante no disponible.'; END IF;
 SELECT m.id_venta,m.id_usuario_registro,m.estado_revision,m.id_metodo_pago,
    m.monto_pendiente_revision,m.tipo_abono,
    v.id_reserva,v.id_moneda,v.precio_venta,ev.codigo AS estado_venta,
    mv.codigo AS modalidad
 INTO v_m FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 WHERE m.id_venta=v_d.id_venta FOR UPDATE OF m;
 IF NOT FOUND OR v_m.estado_revision<>'PENDIENTE'
   OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v_m.id_venta)
   OR p_actor=v_m.id_usuario_registro
 THEN RAISE EXCEPTION 'VENTA_NO_APTA|Requiere venta contratada y revisión aprobada.'; END IF;
 SELECT d.* INTO v_d FROM public.fin_ventas_desglose_comprobantes_v1 d
 WHERE d.id_desglose=p_desglose AND d.id_venta=v_m.id_venta FOR UPDATE;
 IF NOT FOUND OR v_d.estado<>'APROBADO' OR v_d.id_pago IS NOT NULL
 THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|Soporte sin aprobar, ya conciliado o no disponible.'; END IF;
 IF EXISTS(
   SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
   WHERE d.id_venta=v_m.id_venta AND d.estado='OBSERVADO')
 THEN RAISE EXCEPTION 'DESGLOSE_OBSERVADO|Resuelva los soportes observados antes de conciliar.'; END IF;
 IF (SELECT count(*) FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v_m.id_venta)
      <>(SELECT count(*) FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v_m.id_venta)
   OR (SELECT sum(d.monto) FROM public.fin_ventas_desglose_comprobantes_v1 d
       WHERE d.id_venta=v_m.id_venta)<>v_m.monto_pendiente_revision
 THEN RAISE EXCEPTION 'DESGLOSE_INCOMPLETO|La distribución no cubre todos los comprobantes o el total.'; END IF;
 SELECT c.* INTO v_doc FROM public.ven_ventas_comprobantes c
 WHERE c.id_comprobante=v_d.id_comprobante AND c.id_venta=v_d.id_venta FOR UPDATE;
 IF NOT FOUND OR v_doc.estado_revision<>'APROBADO'
 OR NOT EXISTS(
   SELECT 1 FROM storage.objects o
   WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v_doc.clave_archivo
     AND o.archived_at IS NULL AND o.is_delete_marker=FALSE
     AND lower(coalesce(o.metadata->>'mimetype',''))=v_doc.tipo_mime
     AND coalesce((o.metadata->>'size')::BIGINT,0)=v_doc.tamanio_bytes
 )
 THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|El archivo aprobado no está disponible.'; END IF;

 SELECT c.id_cuenta_financiera,c.codigo,c.id_moneda,c.permite_ingresos,
   c.activo,c.fecha_cierre,t.codigo AS tipo
 INTO v_cuenta
 FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera t ON t.id_tipo_cuenta_financiera=c.id_tipo_cuenta_financiera
 WHERE c.id_cuenta_financiera=p_cuenta FOR UPDATE OF c;
 IF NOT FOUND OR NOT v_cuenta.activo OR NOT v_cuenta.permite_ingresos
   OR v_cuenta.fecha_cierre IS NOT NULL OR v_cuenta.codigo ILIKE 'DEMO-%'
   OR v_cuenta.id_moneda<>v_m.id_moneda
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Elija una cuenta receptora real y en la moneda correcta.'; END IF;
 SELECT codigo INTO v_metodo FROM public.cfg_metodos_pago
 WHERE id_metodo_pago=v_m.id_metodo_pago AND activo;
 IF v_metodo NOT IN('TRANSFERENCIA','DEPOSITO','YAPE_PLIN','EFECTIVO')
   OR (v_metodo IN('TRANSFERENCIA','DEPOSITO') AND v_cuenta.tipo<>'BANCO')
   OR (v_metodo='YAPE_PLIN' AND v_cuenta.tipo<>'BILLETERA_DIGITAL')
   OR (v_metodo='EFECTIVO' AND v_cuenta.tipo<>'CAJA')
 THEN RAISE EXCEPTION 'METODO_INCOMPATIBLE|Medio de pago incompatible con la cuenta.'; END IF;
 v_ref:=NULLIF(btrim(v_d.numero_operacion),'');
 IF v_metodo<>'EFECTIVO' AND length(coalesce(v_ref,''))<4
 THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|No se identificó el abono bancario.'; END IF;
 IF v_ref IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(
     'FIN_VENTA:'||v_m.id_moneda::TEXT||':'||lower(v_ref),0));
   IF EXISTS(
     SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago)
     WHERE p.id_moneda=v_m.id_moneda AND ep.codigo='CONFIRMADO'
       AND lower(btrim(coalesce(p.numero_operacion,'')))=lower(v_ref)
   ) THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|Abono ya registrado en una operación.'; END IF;
 END IF;

 IF v_m.modalidad='CONTADO' AND v_m.tipo_abono='CONTADO' THEN
   IF v_m.id_reserva IS NOT NULL THEN
     v_reserva:=CASE WHEN v_m.estado_venta='PENDIENTE' THEN sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(v_m.id_venta,v_m.id_reserva) ELSE public.fn_sep_credito_venta_confirmado_v1(v_m.id_venta,v_m.id_reserva) END;
     IF v_reserva IS NULL THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero el crédito de separación en una cuenta real.'; END IF;
   END IF;
   IF v_m.monto_pendiente_revision<>round(v_m.precio_venta-v_reserva,2)
   THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|El saldo al contado no cuadra con la separación.'; END IF;
 ELSIF v_m.modalidad='FINANCIADA' AND v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' AND sgi_finanzas_privado.fn_fin_credito_previo_venta_v1(v_m.id_venta,v_m.id_reserva) IS NULL
   THEN RAISE EXCEPTION 'SEPARACION_NO_CONCILIADA|Concilie primero la separación.'; END IF;
   SELECT pp.id_plan_pago,pp.monto_inicial,pp.id_moneda,pp.es_vigente,e.codigo AS estado_plan
   INTO v_plan FROM public.pag_planes_pago pp
   JOIN public.cfg_estados_plan_pago e ON e.id_estado_plan_pago=pp.id_estado_plan_pago
   WHERE pp.id_venta=v_m.id_venta AND pp.es_vigente FOR UPDATE OF pp;
   IF NOT FOUND OR NOT v_plan.es_vigente OR v_plan.estado_plan<>(CASE WHEN v_m.estado_venta='PENDIENTE' THEN 'PENDIENTE' ELSE 'ACTIVO' END)
     OR v_plan.id_moneda<>v_m.id_moneda
     OR v_plan.monto_inicial<>v_m.monto_pendiente_revision
   THEN RAISE EXCEPTION 'INICIAL_INCONSISTENTE|El cronograma no coincide con la inicial.'; END IF;
   v_plan_id:=v_plan.id_plan_pago;
   -- Nunca utilizar abonos de otras vías como si fueran parte de esta distribución.
   IF EXISTS(
     SELECT 1 FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
     WHERE a.id_plan_pago=v_plan_id AND a.activo AND t.codigo='INICIAL'
       AND NOT EXISTS(
         SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
         WHERE d.id_pago=a.id_pago AND d.id_venta=v_m.id_venta AND d.estado='CONCILIADO')
   ) THEN RAISE EXCEPTION 'INICIAL_PREEXISTENTE|Otra vía ya registró una inicial: conciliar manualmente.'; END IF;
 ELSE RAISE EXCEPTION 'MODALIDAD_INCONSISTENTE|El comprobante no coincide con modalidad de venta.'; END IF;

 IF EXISTS(
   SELECT 1 FROM public.pag_pagos p
   JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
   WHERE p.id_venta=v_m.id_venta AND p.id_reserva IS NULL AND ep.codigo<>'ANULADO'
     AND NOT EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota c WHERE c.id_pago=p.id_pago)
     AND NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
       WHERE d.id_pago=p.id_pago AND d.id_venta=v_m.id_venta AND d.estado='CONCILIADO')
 ) THEN RAISE EXCEPTION 'PAGO_PREEXISTENTE|Existe un abono adicional no conciliado con el desglose.'; END IF;

 v_codigo_categoria:=CASE WHEN v_m.tipo_abono='INICIAL'
   THEN 'INGRESO_INICIAL_VENTA' ELSE 'INGRESO_VENTA_LOTE' END;
 SELECT cat.id_categoria INTO v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
 WHERE cat.codigo=v_codigo_categoria AND cat.activo AND t.codigo='INGRESO';
 IF v_categoria IS NULL THEN RAISE EXCEPTION 'CATEGORIA_NO_APTA|No existe categoría contable adecuada.'; END IF;
 SELECT id_estado_pago INTO STRICT v_est_pago FROM public.cfg_estados_pago
 WHERE codigo='CONFIRMADO' AND activo;
 SELECT id_estado_voucher INTO STRICT v_est_voucher FROM public.cfg_estados_voucher
 WHERE codigo='APROBADO' AND activo;
 SELECT id_estado_movimiento_financiero INTO STRICT v_est_mov FROM public.cfg_estados_movimiento_financiero
 WHERE codigo='CONFIRMADO' AND activo;

 INSERT INTO public.pag_pagos(
   id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,
   codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro,
   id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   NULL,v_m.id_venta,v_plan_id,v_est_pago,v_m.id_metodo_pago,v_m.id_moneda,
   'PAG-VTD-'||v_d.id_desglose,v_d.monto,
   p_fecha::TIMESTAMP AT TIME ZONE 'America/Lima',v_ref,
   left(coalesce(p_observaciones,'Conciliación del comprobante de venta'),255),
   v_m.id_usuario_registro,p_actor,now()
 ) RETURNING id_pago INTO v_pago;

 INSERT INTO public.pag_vouchers(
   id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
   clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,
   fecha_validacion,id_usuario_validacion,observaciones_validacion,activo
 ) VALUES(
   v_pago,v_est_voucher,'VOU-VTD-'||v_d.id_desglose,1,v_doc.nombre_archivo,
   v_doc.clave_archivo,v_doc.tipo_mime,v_doc.tamanio_bytes,v_doc.fecha_carga,
   v_m.id_usuario_registro,now(),p_actor,
   'Evidencia individual revisada del desglose de venta',TRUE
 ) RETURNING id_voucher INTO v_voucher;

 INSERT INTO public.fin_movimientos(
   id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,
   codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,
   id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion
 ) VALUES(
   v_categoria,p_cuenta,v_est_mov,v_pago,
   'FIN-VTD-'||v_d.id_desglose,v_d.monto,
   p_fecha::TIMESTAMP AT TIME ZONE 'America/Lima',v_ref,
   CASE WHEN v_m.tipo_abono='INICIAL' THEN 'Inicial de venta ' ELSE 'Cobro de venta ' END||v_m.id_venta,
   left(coalesce(p_observaciones,'Conciliación bancaria por evidencia'),500),
   p_actor,p_actor,now()
 ) RETURNING id_movimiento INTO v_mov;

 IF v_m.tipo_abono='INICIAL' THEN
   IF v_m.estado_venta='PENDIENTE' THEN
     v_aplicacion:=sgi_finanzas_privado.sp_fin_aplicar_inicial_precontrato_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,v_d.monto,
     'Inicial conciliada por comprobante individual');
   ELSE
     v_aplicacion:=public.sp_fin_aplicar_pago_confirmado_v1(
     p_actor,gen_random_uuid(),v_pago,'INICIAL',NULL,v_d.monto,
     'Inicial conciliada por comprobante individual');
   END IF;
 END IF;

 UPDATE public.fin_ventas_desglose_comprobantes_v1 SET
   estado='CONCILIADO',id_pago=v_pago,id_movimiento=v_mov,
   id_cuenta_financiera=p_cuenta,id_conciliador=p_actor,fecha_conciliacion=now()
 WHERE id_desglose=v_d.id_desglose;
 INSERT INTO public.fin_ventas_desglose_eventos_v1(
   id_venta,id_comprobante,id_actor,accion,datos
 ) VALUES(v_d.id_venta,v_d.id_comprobante,p_actor,'CONCILIAR_EVIDENCIA',
   jsonb_build_object('idDesglose',v_d.id_desglose,'idPago',v_pago,'idMovimiento',v_mov,
    'monto',v_d.monto,'numeroOperacion',v_ref,'idCuenta',p_cuenta));

 SELECT count(*) INTO v_count
 FROM public.fin_ventas_desglose_comprobantes_v1
 WHERE id_venta=v_m.id_venta AND estado<>'CONCILIADO';
 IF v_count=0 THEN
   UPDATE public.ven_ventas_medios_pago SET estado_revision='APROBADO'
     WHERE id_venta=v_m.id_venta;
 END IF;
 RETURN jsonb_build_object(
   'estado','CONCILIADO','idVenta',v_d.id_venta,'idDesglose',v_d.id_desglose,
   'idPago',v_pago,'idVoucher',v_voucher,'idMovimiento',v_mov,
   'idAplicacionInicial',v_aplicacion->'idAplicacion','monto',v_d.monto,
   'comprobantesRestantes',v_count,'dineroConfirmado',TRUE
 );
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.fn_fin_validar_observacion_venta_v1(p_actor bigint, p_venta bigint, p_comprobante bigint, p_desglose bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE m record;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos financieros.'; END IF;
 SELECT mp.estado_revision,mp.id_usuario_registro,ev.codigo estado_venta INTO m
 FROM public.ven_ventas_medios_pago mp JOIN public.ven_ventas v USING(id_venta)
 JOIN public.cfg_estados_venta ev USING(id_estado_venta)
 WHERE mp.id_venta=p_venta FOR UPDATE OF mp;
 IF NOT FOUND OR m.estado_revision IS DISTINCT FROM 'PENDIENTE' OR NOT sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta)
 THEN RAISE EXCEPTION 'VENTA_NO_APTA|Cobro no pendiente.'; END IF;
 IF p_actor=m.id_usuario_registro THEN RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|Debe revisar otro usuario.'; END IF;
 IF p_desglose IS NOT NULL THEN
   IF NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
     WHERE d.id_desglose=p_desglose AND d.id_venta=p_venta AND d.id_comprobante=p_comprobante AND d.estado='PENDIENTE')
   THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|Desglose no pendiente o ajeno a la venta.'; END IF;
 ELSIF p_comprobante IS NOT NULL THEN
   IF (SELECT count(*) FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta)<>1
     OR NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta AND id_comprobante=p_comprobante AND estado_revision='PENDIENTE')
     OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 WHERE id_venta=p_venta)
   THEN RAISE EXCEPTION 'COMPROBANTE_NO_APTO|Utiliza el detalle individual de los comprobantes.'; END IF;
 ELSIF EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta)
 THEN RAISE EXCEPTION 'COMPROBANTE_NO_APTO|Selecciona el comprobante original.'; END IF;
END $function$;

CREATE OR REPLACE FUNCTION public.sp_crm_autorizar_carga_contrato_v6(p_actor bigint, p_contrato bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_id_venta bigint;
    v_estado_contrato varchar;
    v_estado_venta varchar;
    v_codigo_contrato varchar;
    v_codigo_venta varchar;
BEGIN
    IF p_actor IS NULL OR p_actor <= 0 OR p_contrato IS NULL OR p_contrato <= 0 THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Usuario o contrato invalido.';
    END IF;

    IF NOT COALESCE(
        public.fn_usuario_tiene_permiso_seguridad(p_actor, 'sales.edit'), false
    ) THEN
        RAISE EXCEPTION 'DENEGADO|Se requiere sales.edit.';
    END IF;

    SELECT c.id_venta, ec.codigo, ev.codigo, c.codigo, v.codigo
      INTO v_id_venta,v_estado_contrato,v_estado_venta,v_codigo_contrato,v_codigo_venta
    FROM public.ven_contratos c
    JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
    JOIN public.ven_ventas v ON v.id_venta=c.id_venta
    JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
    WHERE c.id_contrato=p_contrato;

    IF v_id_venta IS NULL THEN
        RAISE EXCEPTION 'CONTRATO_NO_EXISTE|El contrato no existe.';
    END IF;

    IF v_estado_contrato<>'PENDIENTE_FIRMA'
       OR v_estado_venta<>'PENDIENTE'
       OR v_codigo_venta NOT LIKE 'VTA-PND-%'
       OR v_codigo_contrato NOT LIKE 'CON-PND-%' THEN
        RAISE EXCEPTION 'CONTRATO_NO_EDITABLE|Solo contratos nuevos pendientes de firma admiten PDF.';
    END IF;

    IF NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_id_venta) THEN
      RAISE EXCEPTION 'PAGO_NO_CONCILIADO|Debe aprobarse y conciliarse el importe completo antes de cargar el contrato.';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM storage.buckets b
        WHERE b.id='contratos-firmados-private'
        AND b.public=false
        AND b.file_size_limit=10485760
        AND b.allowed_mime_types=ARRAY['application/pdf']::text[]
    ) THEN
        RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Bucket privado de contratos no configurado.';
    END IF;

    RETURN jsonb_build_object(
        'autorizado',true,
        'idContrato',p_contrato,
        'idVenta',v_id_venta,
        'bucket','contratos-firmados-private',
        'maxBytes',10485760,
        'mime','application/pdf',
        'mensaje','Documento PDF autorizado para carga; firma aun no verificada.'
    );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_registrar_evidencia_contrato_v6(p_actor bigint, p_contrato bigint, p_clave_archivo character varying, p_nombre_original character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado_contrato varchar;
 v_estado_venta varchar;
 v_id_venta bigint;
 v_storage_id uuid;
 v_tamano bigint;
 v_mime text;
 v_id_archivo bigint;
 v_codigo varchar;
 v_version integer;
 v_patron text;
 v_nombre_anterior varchar;
 v_clave_anterior varchar;
 v_reemplazo bigint;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_contrato IS NULL OR p_contrato<=0 THEN
  RAISE EXCEPTION 'DATOS_INVALIDOS|Actor o contrato invalido.';
 END IF;
 IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.edit'),false) THEN
  RAISE EXCEPTION 'DENEGADO|Se requiere sales.edit.';
 END IF;
 IF p_nombre_original IS NULL
  OR length(btrim(p_nombre_original)) NOT BETWEEN 5 AND 255
  OR p_nombre_original !~* '\.pdf$'
  OR p_nombre_original ~ '[/\\[:cntrl:]]' THEN
  RAISE EXCEPTION 'DATOS_INVALIDOS|Nombre de PDF invalido.';
 END IF;
 v_patron := '^contratos/' || p_contrato::text ||
  '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$';
 IF p_clave_archivo IS NULL OR p_clave_archivo !~ v_patron THEN
  RAISE EXCEPTION 'ARCHIVO_INVALIDO|Ruta de objeto no autorizada para este contrato.';
 END IF;
 SELECT c.id_venta,ec.codigo,ev.codigo
 INTO v_id_venta,v_estado_contrato,v_estado_venta
 FROM public.ven_contratos c
 JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
 JOIN public.ven_ventas v ON v.id_venta=c.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 WHERE c.id_contrato=p_contrato FOR UPDATE OF c;
 IF v_id_venta IS NULL THEN
  RAISE EXCEPTION 'CONTRATO_NO_EXISTE|Contrato no encontrado.';
 END IF;
 IF v_estado_contrato<>'PENDIENTE_FIRMA' OR v_estado_venta<>'PENDIENTE' THEN
  RAISE EXCEPTION 'CONTRATO_NO_EDITABLE|La venta y contrato deben estar pendientes de firma.';
 END IF;
 PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_id_venta FOR UPDATE;
 IF NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_id_venta) THEN RAISE EXCEPTION 'PAGO_NO_CONCILIADO|Debe aprobarse y conciliarse el importe completo antes de registrar el PDF.'; END IF;
 IF EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones WHERE id_contrato=p_contrato) THEN
  RAISE EXCEPTION 'CONTRATO_NO_EDITABLE|El contrato tiene aprobacion.';
 END IF;
 SELECT o.id,(o.metadata->>'size')::bigint,o.metadata->>'mimetype'
 INTO v_storage_id,v_tamano,v_mime
 FROM storage.objects o
 WHERE o.bucket_id='contratos-firmados-private' AND o.name=p_clave_archivo;
 IF v_storage_id IS NULL THEN
  RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|El PDF no ha sido cargado al bucket privado.';
 END IF;
 IF v_mime IS DISTINCT FROM 'application/pdf'
    OR v_tamano IS NULL OR v_tamano<=0 OR v_tamano>10485760 THEN
  RAISE EXCEPTION 'ARCHIVO_INVALIDO|El archivo no cumple con tipo PDF y limite de 10 MB.';
 END IF;
 IF EXISTS (SELECT 1 FROM public.ven_contratos_archivos WHERE clave_archivo=p_clave_archivo) THEN
  RAISE EXCEPTION 'ARCHIVO_DUPLICADO|Ese objeto ya esta vinculado a un contrato.';
 END IF;

 SELECT COALESCE(MAX(numero_version),0)+1 INTO v_version
 FROM public.ven_contratos_archivos WHERE id_contrato=p_contrato;

 SELECT id_contrato_archivo,codigo,nombre_archivo_original,clave_archivo
 INTO v_id_archivo,v_codigo,v_nombre_anterior,v_clave_anterior
 FROM public.ven_contratos_archivos
 WHERE id_contrato=p_contrato AND vigente=true
 FOR UPDATE;

 IF v_id_archivo IS NULL THEN
  v_id_archivo := nextval(
   pg_get_serial_sequence('public.ven_contratos_archivos','id_contrato_archivo'));
  v_codigo := 'EVD-CTR-'||lpad(v_id_archivo::text,8,'0');
  INSERT INTO public.ven_contratos_archivos(
   id_contrato_archivo,id_contrato,codigo,numero_version,
   nombre_documento,nombre_archivo_original,clave_archivo,
   tipo_mime,tamano_bytes,hash_archivo,vigente,visible_cliente,
   fecha_documento,fecha_publicacion_cliente,id_usuario_publicacion,
   observaciones,id_usuario_carga
  ) OVERRIDING SYSTEM VALUE
  VALUES(v_id_archivo,p_contrato,v_codigo,v_version,
   'Documento contractual PDF pendiente de verificacion',
   btrim(p_nombre_original),p_clave_archivo,v_mime,v_tamano,
   NULL,true,false,NULL,NULL,NULL,
   'Archivo recibido; firma documental no validada',p_actor);
 ELSE
  UPDATE public.ven_contratos_archivos
  SET numero_version=v_version,
      nombre_documento='Documento contractual PDF pendiente de verificacion',
      nombre_archivo_original=btrim(p_nombre_original),
      clave_archivo=p_clave_archivo,
      tipo_mime=v_mime,
      tamano_bytes=v_tamano,
      hash_archivo=NULL,
      visible_cliente=false,
      fecha_documento=NULL,
      fecha_publicacion_cliente=NULL,
      id_usuario_publicacion=NULL,
      observaciones='Archivo reemplazado; firma documental no validada',
      id_usuario_carga=p_actor,
      fecha_carga=now(),
      fecha_actualizacion=now()
  WHERE id_contrato_archivo=v_id_archivo;
  INSERT INTO public.ven_contratos_pdf_reemplazos(
   id_contrato,id_contrato_archivo,id_usuario_reemplazo,
   nombre_anterior,nombre_nuevo,clave_anterior)
  VALUES(p_contrato,v_id_archivo,p_actor,
   v_nombre_anterior,btrim(p_nombre_original),v_clave_anterior)
  RETURNING id_reemplazo INTO v_reemplazo;
 END IF;

 RETURN jsonb_build_object(
  'success',true,'idContrato',p_contrato,
  'idContratoArchivo',v_id_archivo,
  'codigoArchivo',v_codigo,'numeroVersion',v_version,
  'claveArchivo',p_clave_archivo,'tamanoBytes',v_tamano,
  'tipoMime',v_mime,'firmaValidada',false,
  'contratoVigente',false,
  'reemplazo',v_reemplazo IS NOT NULL,
  'idReemplazoPendienteLimpieza',v_reemplazo,
  'mensaje','PDF registrado como evidencia pendiente de verificacion.');
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_aprobar_firma_contrato_v6(p_actor bigint, p_contrato bigint, p_archivo bigint, p_fecha_firma date, p_firma_revisada boolean, p_observaciones character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_lote bigint;
  v_venta bigint;
  v_prospecto bigint;
  v_estado_lote varchar;
  v_estado_venta varchar;
  v_estado_contrato varchar;
  v_modalidad varchar;
  v_codigo_venta varchar;
  v_codigo_contrato varchar;
  v_precio_venta numeric;
  v_fecha_emision date;
  v_fecha_venta date;
  v_id_estado_lote_actual integer;
  v_id_estado_lote_vendido integer;
  v_id_estado_venta_contratada integer;
  v_id_estado_contrato_vigente integer;
  v_id_estado_prospecto_convertido integer;
  v_id_estado_plan_activo integer;
  v_id_estado_cuota_pendiente integer;
  v_id_tipo_seguimiento integer;
  v_clave_archivo varchar;
  v_mime_archivo varchar;
  v_tamano_archivo bigint;
  v_storage_id uuid;
  v_mime_storage varchar;
  v_tamano_storage bigint;
  v_plan bigint;
  v_estado_plan varchar;
  v_num_cuotas integer;
  v_capital numeric;
  v_monto_plan numeric;
  v_inicial numeric;
  v_cuota_base numeric;
  v_tasa_mensual numeric;
  v_tasa_aplicada numeric;
  v_es_frances boolean;
  v_cuota_francesa numeric;
  v_saldo_restante numeric;
  v_interes_cuota numeric;
  v_interes_acumulado numeric;
  v_interes_previsto numeric;
  v_importe_cuota numeric;
  v_primer_vencimiento date;
  v_cuotas_creadas integer := 0;
  v_aprobacion bigint;
  v_pago_separacion jsonb;
  v_i integer;
BEGIN
  IF p_actor IS NULL OR p_actor <= 0
     OR p_contrato IS NULL OR p_contrato <= 0
     OR p_archivo IS NULL OR p_archivo <= 0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Identificadores obligatorios invalidos.';
  END IF;

  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.approve'),false) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere sales.approve.';
  END IF;

  IF p_firma_revisada IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La revision manual de firma debe estar confirmada.';
  END IF;

  IF p_fecha_firma IS NULL OR p_fecha_firma > current_date THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|Fecha de firma invalida o futura.';
  END IF;

  IF p_observaciones IS NULL OR length(btrim(p_observaciones)) NOT BETWEEN 15 AND 500 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Indicar observaciones de revision de 15 a 500 caracteres.';
  END IF;

  -- Orden de bloqueo: lote -> venta y contrato -> evidencia -> plan.
  SELECT v.id_lote INTO v_lote
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  WHERE c.id_contrato=p_contrato;

  IF v_lote IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_EXISTE|El contrato no existe.';
  END IF;

  PERFORM 1 FROM public.inm_lotes WHERE id_lote=v_lote FOR UPDATE;

  SELECT v.id_venta,v.codigo,ev.codigo,c.codigo,ec.codigo,
         m.codigo,v.precio_venta,c.fecha_emision,v.fecha_venta::date,
         el.codigo,l.id_estado_lote
  INTO v_venta,v_codigo_venta,v_estado_venta,v_codigo_contrato,v_estado_contrato,
       v_modalidad,v_precio_venta,v_fecha_emision,v_fecha_venta,
       v_estado_lote,v_id_estado_lote_actual
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
  JOIN public.cfg_modalidades_venta m ON m.id_modalidad_venta=v.id_modalidad_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
  WHERE c.id_contrato=p_contrato AND v.id_lote=v_lote
  FOR UPDATE OF v,c;

  IF v_venta IS NULL
     OR v_estado_venta<>'PENDIENTE'
     OR v_estado_contrato<>'PENDIENTE_FIRMA'
     OR v_estado_lote<>'RESERVADO'
     OR v_codigo_venta NOT LIKE 'VTA-PND-%'
     OR v_codigo_contrato NOT LIKE 'CON-PND-%' THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Venta, contrato o lote no admiten la aprobacion.';
  END IF;

  PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_venta FOR UPDATE;
  IF NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_venta) THEN
    RAISE EXCEPTION 'PAGO_NO_CONCILIADO|La firma no puede aprobarse hasta completar la validación financiera.';
  END IF;
  IF p_fecha_firma < greatest(coalesce(v_fecha_emision,v_fecha_venta),v_fecha_venta) THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La firma no puede ser anterior a la venta o emision.';
  END IF;

  IF EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones WHERE id_contrato=p_contrato) THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|El contrato ya cuenta con aprobacion.';
  END IF;

  SELECT a.clave_archivo,a.tipo_mime,a.tamano_bytes
  INTO v_clave_archivo,v_mime_archivo,v_tamano_archivo
  FROM public.ven_contratos_archivos a
  WHERE a.id_contrato_archivo=p_archivo
    AND a.id_contrato=p_contrato
    AND a.vigente=true
  FOR UPDATE OF a;

  IF v_clave_archivo IS NULL OR v_clave_archivo !~
    ('^contratos/'||p_contrato::text||
     '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$') THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|PDF vigente no vinculado al contrato.';
  END IF;

  SELECT o.id, o.metadata->>'mimetype', (o.metadata->>'size')::bigint
  INTO v_storage_id,v_mime_storage,v_tamano_storage
  FROM storage.objects o
  WHERE o.bucket_id='contratos-firmados-private'
    AND o.name=v_clave_archivo;

  IF v_storage_id IS NULL
     OR v_mime_archivo IS DISTINCT FROM 'application/pdf'
     OR v_mime_storage IS DISTINCT FROM 'application/pdf'
     OR v_tamano_archivo IS NULL
     OR v_tamano_archivo <= 0
     OR v_tamano_archivo>10485760
     OR v_tamano_storage IS DISTINCT FROM v_tamano_archivo THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|Archivo PDF no disponible o alterado en Storage.';
  END IF;

  SELECT pr.id_prospecto INTO v_prospecto
  FROM public.ven_ventas_clientes vc
  JOIN public.crm_clientes cli ON cli.id_cliente=vc.id_cliente
  JOIN public.crm_prospectos pr ON pr.id_persona=cli.id_persona
  WHERE vc.id_venta=v_venta AND vc.titular AND cli.activo AND pr.activo
  LIMIT 1;

  IF v_prospecto IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|No existe prospecto titular activo.';
  END IF;

  SELECT id_estado_lote INTO v_id_estado_lote_vendido
  FROM public.cfg_estados_lote WHERE codigo='VENDIDO' AND activo=true;

  SELECT id_estado_venta INTO v_id_estado_venta_contratada
  FROM public.cfg_estados_venta WHERE codigo='CONTRATADA' AND activo=true;

  SELECT id_estado_contrato INTO v_id_estado_contrato_vigente
  FROM public.cfg_estados_contrato WHERE codigo='VIGENTE' AND activo=true;

  SELECT id_estado_prospecto INTO v_id_estado_prospecto_convertido
  FROM public.cfg_estados_prospecto WHERE codigo='CONVERTIDO' AND activo=true;

  IF v_id_estado_lote_vendido IS NULL OR v_id_estado_venta_contratada IS NULL
     OR v_id_estado_contrato_vigente IS NULL OR v_id_estado_prospecto_convertido IS NULL THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados necesarios.';
  END IF;

  IF v_modalidad='FINANCIADA' THEN
    SELECT p.id_plan_pago, ep.codigo,p.numero_cuotas,p.capital_financiado,
           p.monto_venta,p.monto_inicial+p.monto_reserva_aplicada,p.tasa_interes_pct,p.monto_interes_total
    INTO v_plan,v_estado_plan,v_num_cuotas,v_capital,v_monto_plan,v_inicial,v_tasa_mensual,v_interes_previsto
    FROM public.pag_planes_pago p
    JOIN public.cfg_estados_plan_pago ep
      ON ep.id_estado_plan_pago=p.id_estado_plan_pago
    WHERE p.id_venta=v_venta AND p.es_vigente=true
    FOR UPDATE OF p;

    IF v_plan IS NULL OR v_estado_plan<>'PENDIENTE'
       OR v_num_cuotas NOT BETWEEN 1 AND 36 OR v_capital<=0
       OR v_monto_plan<>v_precio_venta
       OR v_capital<>(v_monto_plan-v_inicial)
       OR EXISTS (SELECT 1 FROM public.pag_cuotas cu WHERE cu.id_plan_pago=v_plan)
       OR EXISTS (SELECT 1 FROM public.pag_pagos pg WHERE pg.id_venta=v_venta)
    THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Plan financiado no apto para activar.';
    END IF;

    SELECT id_estado_plan_pago INTO v_id_estado_plan_activo
    FROM public.cfg_estados_plan_pago
    WHERE codigo='ACTIVO' AND activo=true;

    SELECT id_estado_cuota INTO v_id_estado_cuota_pendiente
    FROM public.cfg_estados_cuota
    WHERE codigo='PENDIENTE' AND activo=true;

    IF v_id_estado_plan_activo IS NULL OR v_id_estado_cuota_pendiente IS NULL THEN
      RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados del plan/cuotas.';
    END IF;

  ELSIF v_modalidad='CONTADO' THEN
    IF EXISTS (SELECT 1 FROM public.pag_planes_pago p WHERE p.id_venta=v_venta AND p.es_vigente)
       OR EXISTS (SELECT 1 FROM public.pag_pagos pg WHERE pg.id_venta=v_venta) THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|La venta contado requiere revision financiera.';
    END IF;
  ELSE
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Modalidad de venta no admitida.';
  END IF;

  UPDATE public.ven_contratos
  SET id_estado_contrato=v_id_estado_contrato_vigente,
      fecha_firma=p_fecha_firma,
      fecha_inicio_vigencia=p_fecha_firma,
      observaciones=concat('Firma revisada; aprobacion usuario ',p_actor::text),
      fecha_actualizacion=now()
  WHERE id_contrato=p_contrato;

  UPDATE public.ven_ventas
  SET id_estado_venta=v_id_estado_venta_contratada,
      fecha_actualizacion=now()
  WHERE id_venta=v_venta;

  UPDATE public.inm_lotes
  SET id_estado_lote=v_id_estado_lote_vendido,
      fecha_actualizacion=now()
  WHERE id_lote=v_lote;

  INSERT INTO public.inm_lotes_historial_estado(
    id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario
  ) VALUES(
    v_lote,v_id_estado_lote_actual,v_id_estado_lote_vendido,
    left('Venta contratada '||v_codigo_venta,255),now(),p_actor
  );

  UPDATE public.crm_prospectos
  SET id_estado_prospecto=v_id_estado_prospecto_convertido,
      fecha_conversion=now(),fecha_actualizacion=now()
  WHERE id_prospecto=v_prospecto;

  IF v_modalidad='FINANCIADA' THEN
    v_primer_vencimiento:=(p_fecha_firma + interval '1 month')::date;

    UPDATE public.pag_planes_pago
    SET id_estado_plan_pago=v_id_estado_plan_activo,
        fecha_inicio=p_fecha_firma,
        fecha_primera_cuota=v_primer_vencimiento,
        descripcion_condiciones=CASE
          WHEN descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
            THEN descripcion_condiciones
          ELSE 'Plan activo desde firma contractual validada'
        END,
        fecha_actualizacion=now()
    WHERE id_plan_pago=v_plan;

    INSERT INTO public.pag_planes_pago_historial_estado(
      id_plan_pago,id_estado_anterior,id_estado_nuevo,
      fecha_cambio,motivo,id_usuario_cambio
    )
    SELECT v_plan,e.id_estado_plan_pago,v_id_estado_plan_activo,
           now(),'Activacion por aprobacion de contrato '||v_codigo_contrato,p_actor
    FROM public.cfg_estados_plan_pago e
    WHERE e.codigo='PENDIENTE' AND e.activo=true;

    v_cuota_base:=trunc(v_capital/v_num_cuotas,2);
    SELECT
      (pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
       OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'),
      CASE
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
          THEN 10::numeric/12
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
          OR pp.descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
          THEN 5::numeric/12
        ELSE coalesce(v_tasa_mensual,0)
      END
    INTO v_es_frances,v_tasa_aplicada
    FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=v_plan;
    IF v_es_frances THEN
      v_cuota_francesa:=round(
          v_capital*(v_tasa_aplicada/100)*
          power(1+(v_tasa_aplicada/100),v_num_cuotas)/
          (power(1+(v_tasa_aplicada/100),v_num_cuotas)-1),2);
    END IF;
    v_saldo_restante:=v_capital;
    v_interes_acumulado:=0;

    FOR v_i IN 1..v_num_cuotas LOOP
      IF v_es_frances THEN
        v_interes_cuota:=round(v_saldo_restante*v_tasa_aplicada/100,2);
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_saldo_restante
          ELSE v_cuota_francesa-v_interes_cuota
        END;
      ELSE
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_capital-v_cuota_base*(v_num_cuotas-1)
          ELSE v_cuota_base
        END;
      END IF;

      IF v_importe_cuota <= 0 THEN
        RAISE EXCEPTION 'PLAN_INCONSISTENTE|Importe de cuota invalido.';
      END IF;

      v_interes_cuota:=round(v_saldo_restante*v_tasa_aplicada/100,2);
      v_saldo_restante:=round(v_saldo_restante-v_importe_cuota,2);
      v_interes_acumulado:=v_interes_acumulado+v_interes_cuota;

      INSERT INTO public.pag_cuotas(
        id_plan_pago,id_estado_cuota,numero_cuota,
        fecha_vencimiento,monto_capital,monto_interes,
        monto_cuota,observaciones
      ) VALUES (
        v_plan,v_id_estado_cuota_pendiente,v_i,
        (p_fecha_firma + make_interval(months=>v_i))::date,
        v_importe_cuota,v_interes_cuota,v_importe_cuota+v_interes_cuota,
        'Cuota generada por contrato firmado'
      );
      v_cuotas_creadas:=v_cuotas_creadas+1;
    END LOOP;
    IF v_interes_acumulado<>coalesce(v_interes_previsto,0)
       OR v_saldo_restante<>0 THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Intereses del cronograma no coinciden con el plan pactado.';
    END IF;
  END IF;

  UPDATE public.ven_contratos_archivos
  SET observaciones='Documento firmado revisado y aprobado manualmente',
      fecha_documento=(p_fecha_firma::timestamp AT TIME ZONE 'UTC'),
      fecha_actualizacion=now()
  WHERE id_contrato_archivo=p_archivo;

  INSERT INTO public.ven_contratos_aprobaciones(
    id_contrato,id_contrato_archivo,id_usuario_aprobacion,
    fecha_firma,firma_revisada,observaciones
  ) VALUES(
    p_contrato,p_archivo,p_actor,p_fecha_firma,true,btrim(p_observaciones)
  ) RETURNING id_aprobacion INTO v_aprobacion;

  SELECT id_tipo_seguimiento INTO v_id_tipo_seguimiento
  FROM public.cfg_tipos_seguimiento WHERE codigo='OTRO' AND activo=true;

  IF v_id_tipo_seguimiento IS NOT NULL THEN
    INSERT INTO public.crm_seguimientos(
      id_prospecto,id_tipo_seguimiento,asunto,detalle,resultado,
      requiere_seguimiento,id_usuario_registro
    ) VALUES(
      v_prospecto,v_id_tipo_seguimiento,
      'Firma contractual aprobada',
      'Contrato '||v_codigo_contrato||', venta '||v_codigo_venta||
      ', archivo '||p_archivo::text||'; aprobado por usuario '||p_actor::text,
      'Comprador convertido',false,p_actor
    );
  END IF;

  -- El credito del pago es atomico con la firma contractual.
  v_pago_separacion := public.sp_crm_aplicar_separacion_a_venta_v1(p_actor,v_venta);

  RETURN jsonb_build_object(
    'success',true,
    'pagoSeparacion',v_pago_separacion,
    'idContrato',p_contrato,'codigoContrato',v_codigo_contrato,
    'idVenta',v_venta,'codigoVenta',v_codigo_venta,
    'idContratoArchivo',p_archivo,'idAprobacion',v_aprobacion,
    'idProspecto',v_prospecto,'idLote',v_lote,
    'estadoContrato','VIGENTE','estadoVenta','CONTRATADA',
    'estadoLote','VENDIDO','esComprador',true,
    'idPlanPago',v_plan,'cuotasGeneradas',v_cuotas_creadas,
    'mensaje','Contrato aprobado y prospecto convertido a comprador.'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_aprobar_firma_contrato_v7(p_actor bigint, p_contrato bigint, p_archivo bigint, p_fecha_firma date, p_firma_revisada boolean, p_observaciones character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_lote bigint;
  v_venta bigint;
  v_prospecto bigint;
  v_estado_lote varchar;
  v_estado_venta varchar;
  v_estado_contrato varchar;
  v_modalidad varchar;
  v_codigo_venta varchar;
  v_codigo_contrato varchar;
  v_precio_venta numeric;
  v_fecha_emision date;
  v_fecha_venta date;
  v_id_estado_lote_actual integer;
  v_id_estado_lote_vendido integer;
  v_id_estado_venta_contratada integer;
  v_id_estado_contrato_vigente integer;
  v_id_estado_prospecto_convertido integer;
  v_id_estado_plan_activo integer;
  v_id_estado_cuota_pendiente integer;
  v_id_tipo_seguimiento integer;
  v_clave_archivo varchar;
  v_mime_archivo varchar;
  v_tamano_archivo bigint;
  v_storage_id uuid;
  v_mime_storage varchar;
  v_tamano_storage bigint;
  v_plan bigint;
  v_estado_plan varchar;
  v_num_cuotas integer;
  v_capital numeric;
  v_monto_plan numeric;
  v_inicial numeric;
  v_cuota_base numeric;
  v_tasa_mensual numeric;
  v_tasa_aplicada numeric;
  v_es_frances boolean;
  v_frances_v2 boolean;
  v_cuota_francesa numeric;
  v_saldo_restante numeric;
  v_interes_cuota numeric;
  v_interes_acumulado numeric;
  v_interes_previsto numeric;
  v_importe_cuota numeric;
  v_primer_vencimiento date;
  v_cuotas_creadas integer := 0;
  v_aprobacion bigint;
  v_pago_separacion jsonb;
  v_i integer;
BEGIN
  IF p_actor IS NULL OR p_actor <= 0
     OR p_contrato IS NULL OR p_contrato <= 0
     OR p_archivo IS NULL OR p_archivo <= 0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Identificadores obligatorios invalidos.';
  END IF;

  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.approve'),false) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere sales.approve.';
  END IF;

  IF p_firma_revisada IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La revision manual de firma debe estar confirmada.';
  END IF;

  IF p_fecha_firma IS NULL OR p_fecha_firma > current_date THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|Fecha de firma invalida o futura.';
  END IF;

  IF p_observaciones IS NULL OR length(btrim(p_observaciones)) NOT BETWEEN 15 AND 500 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Indicar observaciones de revision de 15 a 500 caracteres.';
  END IF;

  -- Orden de bloqueo: lote -> venta y contrato -> evidencia -> plan.
  SELECT v.id_lote INTO v_lote
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  WHERE c.id_contrato=p_contrato;

  IF v_lote IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_EXISTE|El contrato no existe.';
  END IF;

  PERFORM 1 FROM public.inm_lotes WHERE id_lote=v_lote FOR UPDATE;

  SELECT v.id_venta,v.codigo,ev.codigo,c.codigo,ec.codigo,
         m.codigo,v.precio_venta,c.fecha_emision,v.fecha_venta::date,
         el.codigo,l.id_estado_lote
  INTO v_venta,v_codigo_venta,v_estado_venta,v_codigo_contrato,v_estado_contrato,
       v_modalidad,v_precio_venta,v_fecha_emision,v_fecha_venta,
       v_estado_lote,v_id_estado_lote_actual
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
  JOIN public.cfg_modalidades_venta m ON m.id_modalidad_venta=v.id_modalidad_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
  WHERE c.id_contrato=p_contrato AND v.id_lote=v_lote
  FOR UPDATE OF v,c;

  IF v_venta IS NULL
     OR v_estado_venta<>'PENDIENTE'
     OR v_estado_contrato<>'PENDIENTE_FIRMA'
     OR v_estado_lote<>'RESERVADO'
     OR v_codigo_venta NOT LIKE 'VTA-PND-%'
     OR v_codigo_contrato NOT LIKE 'CON-PND-%' THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Venta, contrato o lote no admiten la aprobacion.';
  END IF;

  PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_venta FOR UPDATE;
  IF NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_venta) THEN
    RAISE EXCEPTION 'PAGO_NO_CONCILIADO|La firma no puede aprobarse hasta completar la validación financiera.';
  END IF;
  IF p_fecha_firma < greatest(coalesce(v_fecha_emision,v_fecha_venta),v_fecha_venta) THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La firma no puede ser anterior a la venta o emision.';
  END IF;

  IF EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones WHERE id_contrato=p_contrato) THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|El contrato ya cuenta con aprobacion.';
  END IF;

  SELECT a.clave_archivo,a.tipo_mime,a.tamano_bytes
  INTO v_clave_archivo,v_mime_archivo,v_tamano_archivo
  FROM public.ven_contratos_archivos a
  WHERE a.id_contrato_archivo=p_archivo
    AND a.id_contrato=p_contrato
    AND a.vigente=true
  FOR UPDATE OF a;

  IF v_clave_archivo IS NULL OR v_clave_archivo !~
    ('^contratos/'||p_contrato::text||
     '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$') THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|PDF vigente no vinculado al contrato.';
  END IF;

  SELECT o.id, o.metadata->>'mimetype', (o.metadata->>'size')::bigint
  INTO v_storage_id,v_mime_storage,v_tamano_storage
  FROM storage.objects o
  WHERE o.bucket_id='contratos-firmados-private'
    AND o.name=v_clave_archivo;

  IF v_storage_id IS NULL
     OR v_mime_archivo IS DISTINCT FROM 'application/pdf'
     OR v_mime_storage IS DISTINCT FROM 'application/pdf'
     OR v_tamano_archivo IS NULL
     OR v_tamano_archivo <= 0
     OR v_tamano_archivo>10485760
     OR v_tamano_storage IS DISTINCT FROM v_tamano_archivo THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|Archivo PDF no disponible o alterado en Storage.';
  END IF;

  SELECT pr.id_prospecto INTO v_prospecto
  FROM public.ven_ventas_clientes vc
  JOIN public.crm_clientes cli ON cli.id_cliente=vc.id_cliente
  JOIN public.crm_prospectos pr ON pr.id_persona=cli.id_persona
  WHERE vc.id_venta=v_venta AND vc.titular AND cli.activo AND pr.activo
  LIMIT 1;

  IF v_prospecto IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|No existe prospecto titular activo.';
  END IF;

  SELECT id_estado_lote INTO v_id_estado_lote_vendido
  FROM public.cfg_estados_lote WHERE codigo='VENDIDO' AND activo=true;

  SELECT id_estado_venta INTO v_id_estado_venta_contratada
  FROM public.cfg_estados_venta WHERE codigo='CONTRATADA' AND activo=true;

  SELECT id_estado_contrato INTO v_id_estado_contrato_vigente
  FROM public.cfg_estados_contrato WHERE codigo='VIGENTE' AND activo=true;

  SELECT id_estado_prospecto INTO v_id_estado_prospecto_convertido
  FROM public.cfg_estados_prospecto WHERE codigo='CONVERTIDO' AND activo=true;

  IF v_id_estado_lote_vendido IS NULL OR v_id_estado_venta_contratada IS NULL
     OR v_id_estado_contrato_vigente IS NULL OR v_id_estado_prospecto_convertido IS NULL THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados necesarios.';
  END IF;

  IF v_modalidad='FINANCIADA' THEN
    SELECT p.id_plan_pago, ep.codigo,p.numero_cuotas,p.capital_financiado,
           p.monto_venta,p.monto_inicial+p.monto_reserva_aplicada,p.tasa_interes_pct,p.monto_interes_total
    INTO v_plan,v_estado_plan,v_num_cuotas,v_capital,v_monto_plan,v_inicial,v_tasa_mensual,v_interes_previsto
    FROM public.pag_planes_pago p
    JOIN public.cfg_estados_plan_pago ep
      ON ep.id_estado_plan_pago=p.id_estado_plan_pago
    WHERE p.id_venta=v_venta AND p.es_vigente=true
    FOR UPDATE OF p;

    IF v_plan IS NULL OR v_estado_plan<>'PENDIENTE'
       OR v_num_cuotas NOT BETWEEN 1 AND 36 OR v_capital<=0
       OR v_monto_plan<>v_precio_venta
       OR v_capital<>(v_monto_plan-v_inicial)
       OR EXISTS (SELECT 1 FROM public.pag_cuotas cu WHERE cu.id_plan_pago=v_plan)
       OR EXISTS (SELECT 1 FROM public.pag_pagos pg WHERE pg.id_venta=v_venta)
    THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Plan financiado no apto para activar.';
    END IF;

    SELECT id_estado_plan_pago INTO v_id_estado_plan_activo
    FROM public.cfg_estados_plan_pago
    WHERE codigo='ACTIVO' AND activo=true;

    SELECT id_estado_cuota INTO v_id_estado_cuota_pendiente
    FROM public.cfg_estados_cuota
    WHERE codigo='PENDIENTE' AND activo=true;

    IF v_id_estado_plan_activo IS NULL OR v_id_estado_cuota_pendiente IS NULL THEN
      RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados del plan/cuotas.';
    END IF;

  ELSIF v_modalidad='CONTADO' THEN
    IF EXISTS (SELECT 1 FROM public.pag_planes_pago p WHERE p.id_venta=v_venta AND p.es_vigente)
       OR EXISTS (SELECT 1 FROM public.pag_pagos pg WHERE pg.id_venta=v_venta) THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|La venta contado requiere revision financiera.';
    END IF;
  ELSE
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Modalidad de venta no admitida.';
  END IF;

  UPDATE public.ven_contratos
  SET id_estado_contrato=v_id_estado_contrato_vigente,
      fecha_firma=p_fecha_firma,
      fecha_inicio_vigencia=p_fecha_firma,
      observaciones=concat('Firma revisada; aprobacion usuario ',p_actor::text),
      fecha_actualizacion=now()
  WHERE id_contrato=p_contrato;

  UPDATE public.ven_ventas
  SET id_estado_venta=v_id_estado_venta_contratada,
      fecha_actualizacion=now()
  WHERE id_venta=v_venta;

  UPDATE public.inm_lotes
  SET id_estado_lote=v_id_estado_lote_vendido,
      fecha_actualizacion=now()
  WHERE id_lote=v_lote;

  INSERT INTO public.inm_lotes_historial_estado(
    id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario
  ) VALUES(
    v_lote,v_id_estado_lote_actual,v_id_estado_lote_vendido,
    left('Venta contratada '||v_codigo_venta,255),now(),p_actor
  );

  UPDATE public.crm_prospectos
  SET id_estado_prospecto=v_id_estado_prospecto_convertido,
      fecha_conversion=now(),fecha_actualizacion=now()
  WHERE id_prospecto=v_prospecto;

  IF v_modalidad='FINANCIADA' THEN
    v_primer_vencimiento:=(p_fecha_firma + interval '1 month')::date;

    UPDATE public.pag_planes_pago
    SET id_estado_plan_pago=v_id_estado_plan_activo,
        fecha_inicio=p_fecha_firma,
        fecha_primera_cuota=v_primer_vencimiento,
        descripcion_condiciones=CASE
          WHEN descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
            THEN descripcion_condiciones
          ELSE 'Plan activo desde firma contractual validada'
        END,
        fecha_actualizacion=now()
    WHERE id_plan_pago=v_plan;

    INSERT INTO public.pag_planes_pago_historial_estado(
      id_plan_pago,id_estado_anterior,id_estado_nuevo,
      fecha_cambio,motivo,id_usuario_cambio
    )
    SELECT v_plan,e.id_estado_plan_pago,v_id_estado_plan_activo,
           now(),'Activacion por aprobacion de contrato '||v_codigo_contrato,p_actor
    FROM public.cfg_estados_plan_pago e
    WHERE e.codigo='PENDIENTE' AND e.activo=true;

    v_cuota_base:=trunc(v_capital/v_num_cuotas,2);
    SELECT
      (pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
       OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
        OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'),
      (pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'),
      CASE
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
          OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
          THEN 10::numeric/12
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
          OR pp.descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
          THEN 5::numeric/12
        ELSE coalesce(v_tasa_mensual,0)
      END
    INTO v_es_frances,v_frances_v2,v_tasa_aplicada
    FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=v_plan;
    IF v_es_frances THEN
      v_cuota_francesa:=CASE WHEN v_frances_v2 THEN round(v_capital*(10::numeric/1200)*power(1+(10::numeric/1200),v_num_cuotas)/(power(1+(10::numeric/1200),v_num_cuotas)-1),2) ELSE round(
          v_capital*(v_tasa_aplicada/100)*
          power(1+(v_tasa_aplicada/100),v_num_cuotas)/
          (power(1+(v_tasa_aplicada/100),v_num_cuotas)-1),2) END;
    END IF;
    v_saldo_restante:=v_capital;
    v_interes_acumulado:=0;

    FOR v_i IN 1..v_num_cuotas LOOP
      IF v_es_frances THEN
        v_interes_cuota:=CASE WHEN v_frances_v2 THEN round(v_saldo_restante*10/1200,2) ELSE round(v_saldo_restante*v_tasa_aplicada/100,2) END;
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_saldo_restante
          ELSE v_cuota_francesa-v_interes_cuota
        END;
      ELSE
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_capital-v_cuota_base*(v_num_cuotas-1)
          ELSE v_cuota_base
        END;
      END IF;

      IF v_importe_cuota <= 0 THEN
        RAISE EXCEPTION 'PLAN_INCONSISTENTE|Importe de cuota invalido.';
      END IF;

      v_interes_cuota:=CASE WHEN v_frances_v2 THEN round(v_saldo_restante*10/1200,2) ELSE round(v_saldo_restante*v_tasa_aplicada/100,2) END;
      v_saldo_restante:=round(v_saldo_restante-v_importe_cuota,2);
      v_interes_acumulado:=v_interes_acumulado+v_interes_cuota;

      INSERT INTO public.pag_cuotas(
        id_plan_pago,id_estado_cuota,numero_cuota,
        fecha_vencimiento,monto_capital,monto_interes,
        monto_cuota,observaciones
      ) VALUES (
        v_plan,v_id_estado_cuota_pendiente,v_i,
        (p_fecha_firma + make_interval(months=>v_i))::date,
        v_importe_cuota,v_interes_cuota,v_importe_cuota+v_interes_cuota,
        'Cuota generada por contrato firmado'
      );
      v_cuotas_creadas:=v_cuotas_creadas+1;
    END LOOP;
    IF v_interes_acumulado<>coalesce(v_interes_previsto,0)
       OR v_saldo_restante<>0 THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Intereses del cronograma no coinciden con el plan pactado.';
    END IF;
  END IF;

  UPDATE public.ven_contratos_archivos
  SET observaciones='Documento firmado revisado y aprobado manualmente',
      fecha_documento=(p_fecha_firma::timestamp AT TIME ZONE 'UTC'),
      fecha_actualizacion=now()
  WHERE id_contrato_archivo=p_archivo;

  INSERT INTO public.ven_contratos_aprobaciones(
    id_contrato,id_contrato_archivo,id_usuario_aprobacion,
    fecha_firma,firma_revisada,observaciones
  ) VALUES(
    p_contrato,p_archivo,p_actor,p_fecha_firma,true,btrim(p_observaciones)
  ) RETURNING id_aprobacion INTO v_aprobacion;

  SELECT id_tipo_seguimiento INTO v_id_tipo_seguimiento
  FROM public.cfg_tipos_seguimiento WHERE codigo='OTRO' AND activo=true;

  IF v_id_tipo_seguimiento IS NOT NULL THEN
    INSERT INTO public.crm_seguimientos(
      id_prospecto,id_tipo_seguimiento,asunto,detalle,resultado,
      requiere_seguimiento,id_usuario_registro
    ) VALUES(
      v_prospecto,v_id_tipo_seguimiento,
      'Firma contractual aprobada',
      'Contrato '||v_codigo_contrato||', venta '||v_codigo_venta||
      ', archivo '||p_archivo::text||'; aprobado por usuario '||p_actor::text,
      'Comprador convertido',false,p_actor
    );
  END IF;

  -- El credito del pago es atomico con la firma contractual.
  v_pago_separacion := public.sp_crm_aplicar_separacion_a_venta_v1(p_actor,v_venta);

  RETURN jsonb_build_object(
    'success',true,
    'pagoSeparacion',v_pago_separacion,
    'idContrato',p_contrato,'codigoContrato',v_codigo_contrato,
    'idVenta',v_venta,'codigoVenta',v_codigo_venta,
    'idContratoArchivo',p_archivo,'idAprobacion',v_aprobacion,
    'idProspecto',v_prospecto,'idLote',v_lote,
    'estadoContrato','VIGENTE','estadoVenta','CONTRATADA',
    'estadoLote','VENDIDO','esComprador',true,
    'idPlanPago',v_plan,'cuotasGeneradas',v_cuotas_creadas,
    'mensaje','Contrato aprobado y prospecto convertido a comprador.'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_aprobar_firma_contrato_v8(p_actor bigint, p_contrato bigint, p_archivo bigint, p_fecha_firma date, p_firma_revisada boolean, p_observaciones character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_lote bigint;
  v_venta bigint;
  v_prospecto bigint;
  v_estado_lote varchar;
  v_estado_venta varchar;
  v_estado_contrato varchar;
  v_modalidad varchar;
  v_codigo_venta varchar;
  v_codigo_contrato varchar;
  v_precio_venta numeric;
  v_fecha_emision date;
  v_fecha_venta date;
  v_id_estado_lote_actual integer;
  v_id_estado_lote_vendido integer;
  v_id_estado_venta_contratada integer;
  v_id_estado_contrato_vigente integer;
  v_id_estado_prospecto_convertido integer;
  v_id_estado_plan_activo integer;
  v_id_estado_cuota_pendiente integer;
  v_id_tipo_seguimiento integer;
  v_clave_archivo varchar;
  v_mime_archivo varchar;
  v_tamano_archivo bigint;
  v_storage_id uuid;
  v_mime_storage varchar;
  v_tamano_storage bigint;
  v_plan bigint;
  v_id_politica bigint;
  v_es_politica_versionada boolean;
  v_estado_plan varchar;
  v_num_cuotas integer;
  v_capital numeric;
  v_monto_plan numeric;
  v_inicial numeric;
  v_cuota_base numeric;
  v_tasa_mensual numeric;
  v_tasa_aplicada numeric;
  v_es_frances boolean;
  v_programado jsonb;
  v_fila_programada jsonb;
  v_precio_base numeric;
  v_inicial_adicional numeric;
  v_reserva_base numeric;
  v_frances_v2 boolean;
  v_cuota_francesa numeric;
  v_saldo_restante numeric;
  v_interes_cuota numeric;
  v_interes_acumulado numeric;
  v_interes_previsto numeric;
  v_importe_cuota numeric;
  v_primer_vencimiento date;
  v_cuotas_creadas integer := 0;
  v_aprobacion bigint;
  v_pago_separacion jsonb;
  v_i integer;
BEGIN
  IF p_actor IS NULL OR p_actor <= 0
     OR p_contrato IS NULL OR p_contrato <= 0
     OR p_archivo IS NULL OR p_archivo <= 0 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Identificadores obligatorios invalidos.';
  END IF;

  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.approve'),false) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere sales.approve.';
  END IF;

  IF p_firma_revisada IS DISTINCT FROM true THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La revision manual de firma debe estar confirmada.';
  END IF;

  IF p_fecha_firma IS NULL OR p_fecha_firma > current_date THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|Fecha de firma invalida o futura.';
  END IF;

  IF p_observaciones IS NULL OR length(btrim(p_observaciones)) NOT BETWEEN 15 AND 500 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Indicar observaciones de revision de 15 a 500 caracteres.';
  END IF;

  -- Orden de bloqueo: lote -> venta y contrato -> evidencia -> plan.
  SELECT v.id_lote INTO v_lote
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  WHERE c.id_contrato=p_contrato;

  IF v_lote IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_EXISTE|El contrato no existe.';
  END IF;

  PERFORM 1 FROM public.inm_lotes WHERE id_lote=v_lote FOR UPDATE;

  SELECT v.id_venta,v.codigo,ev.codigo,c.codigo,ec.codigo,
         m.codigo,v.precio_venta,c.fecha_emision,v.fecha_venta::date,
         el.codigo,l.id_estado_lote
  INTO v_venta,v_codigo_venta,v_estado_venta,v_codigo_contrato,v_estado_contrato,
       v_modalidad,v_precio_venta,v_fecha_emision,v_fecha_venta,
       v_estado_lote,v_id_estado_lote_actual
  FROM public.ven_contratos c
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
  JOIN public.cfg_modalidades_venta m ON m.id_modalidad_venta=v.id_modalidad_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
  WHERE c.id_contrato=p_contrato AND v.id_lote=v_lote
  FOR UPDATE OF v,c;

  IF v_venta IS NULL
     OR v_estado_venta<>'PENDIENTE'
     OR v_estado_contrato<>'PENDIENTE_FIRMA'
     OR v_estado_lote<>'RESERVADO'
     OR v_codigo_venta NOT LIKE 'VTA-PND-%'
     OR v_codigo_contrato NOT LIKE 'CON-PND-%' THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Venta, contrato o lote no admiten la aprobacion.';
  END IF;

  PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=v_venta FOR UPDATE;
  IF NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_venta) THEN
    RAISE EXCEPTION 'PAGO_NO_CONCILIADO|La firma no puede aprobarse hasta completar la validación financiera.';
  END IF;
  IF p_fecha_firma < greatest(coalesce(v_fecha_emision,v_fecha_venta),v_fecha_venta) THEN
    RAISE EXCEPTION 'FIRMA_INVALIDA|La firma no puede ser anterior a la venta o emision.';
  END IF;

  IF EXISTS(SELECT 1 FROM public.ven_contratos_aprobaciones WHERE id_contrato=p_contrato) THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|El contrato ya cuenta con aprobacion.';
  END IF;

  SELECT a.clave_archivo,a.tipo_mime,a.tamano_bytes
  INTO v_clave_archivo,v_mime_archivo,v_tamano_archivo
  FROM public.ven_contratos_archivos a
  WHERE a.id_contrato_archivo=p_archivo
    AND a.id_contrato=p_contrato
    AND a.vigente=true
  FOR UPDATE OF a;

  IF v_clave_archivo IS NULL OR v_clave_archivo !~
    ('^contratos/'||p_contrato::text||
     '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.pdf$') THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|PDF vigente no vinculado al contrato.';
  END IF;

  SELECT o.id, o.metadata->>'mimetype', (o.metadata->>'size')::bigint
  INTO v_storage_id,v_mime_storage,v_tamano_storage
  FROM storage.objects o
  WHERE o.bucket_id='contratos-firmados-private'
    AND o.name=v_clave_archivo;

  IF v_storage_id IS NULL
     OR v_mime_archivo IS DISTINCT FROM 'application/pdf'
     OR v_mime_storage IS DISTINCT FROM 'application/pdf'
     OR v_tamano_archivo IS NULL
     OR v_tamano_archivo <= 0
     OR v_tamano_archivo>10485760
     OR v_tamano_storage IS DISTINCT FROM v_tamano_archivo THEN
    RAISE EXCEPTION 'FIRMA_SIN_EVIDENCIA|Archivo PDF no disponible o alterado en Storage.';
  END IF;

  SELECT pr.id_prospecto INTO v_prospecto
  FROM public.ven_ventas_clientes vc
  JOIN public.crm_clientes cli ON cli.id_cliente=vc.id_cliente
  JOIN public.crm_prospectos pr ON pr.id_persona=cli.id_persona
  WHERE vc.id_venta=v_venta AND vc.titular AND cli.activo AND pr.activo
  LIMIT 1;

  IF v_prospecto IS NULL THEN
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|No existe prospecto titular activo.';
  END IF;

  SELECT id_estado_lote INTO v_id_estado_lote_vendido
  FROM public.cfg_estados_lote WHERE codigo='VENDIDO' AND activo=true;

  SELECT id_estado_venta INTO v_id_estado_venta_contratada
  FROM public.cfg_estados_venta WHERE codigo='CONTRATADA' AND activo=true;

  SELECT id_estado_contrato INTO v_id_estado_contrato_vigente
  FROM public.cfg_estados_contrato WHERE codigo='VIGENTE' AND activo=true;

  SELECT id_estado_prospecto INTO v_id_estado_prospecto_convertido
  FROM public.cfg_estados_prospecto WHERE codigo='CONVERTIDO' AND activo=true;

  IF v_id_estado_lote_vendido IS NULL OR v_id_estado_venta_contratada IS NULL
     OR v_id_estado_contrato_vigente IS NULL OR v_id_estado_prospecto_convertido IS NULL THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados necesarios.';
  END IF;

  IF v_modalidad='FINANCIADA' THEN
    SELECT p.id_plan_pago, ep.codigo,p.numero_cuotas,p.capital_financiado,
           p.monto_venta,p.monto_inicial+p.monto_reserva_aplicada,p.tasa_interes_pct,p.monto_interes_total
    INTO v_plan,v_estado_plan,v_num_cuotas,v_capital,v_monto_plan,v_inicial,v_tasa_mensual,v_interes_previsto
    FROM public.pag_planes_pago p
    JOIN public.cfg_estados_plan_pago ep
      ON ep.id_estado_plan_pago=p.id_estado_plan_pago
    WHERE p.id_venta=v_venta AND p.es_vigente=true
    FOR UPDATE OF p;

    IF v_plan IS NULL OR v_estado_plan<>'PENDIENTE'
       OR v_num_cuotas NOT BETWEEN 1 AND 36 OR v_capital<=0
       OR v_monto_plan<>v_precio_venta
       OR v_capital<>(v_monto_plan-v_inicial)
       OR EXISTS (SELECT 1 FROM public.pag_cuotas cu WHERE cu.id_plan_pago=v_plan)
       OR EXISTS (SELECT 1 FROM public.pag_pagos pg WHERE pg.id_venta=v_venta)
    THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Plan financiado no apto para activar.';
    END IF;

    SELECT id_estado_plan_pago INTO v_id_estado_plan_activo
    FROM public.cfg_estados_plan_pago
    WHERE codigo='ACTIVO' AND activo=true;

    SELECT id_estado_cuota INTO v_id_estado_cuota_pendiente
    FROM public.cfg_estados_cuota
    WHERE codigo='PENDIENTE' AND activo=true;

    IF v_id_estado_plan_activo IS NULL OR v_id_estado_cuota_pendiente IS NULL THEN
      RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Faltan estados del plan/cuotas.';
    END IF;

  ELSIF v_modalidad='CONTADO' THEN
    IF EXISTS (SELECT 1 FROM public.pag_planes_pago p WHERE p.id_venta=v_venta AND p.es_vigente)
       OR EXISTS (SELECT 1 FROM public.pag_pagos pg WHERE pg.id_venta=v_venta) THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|La venta contado requiere revision financiera.';
    END IF;
  ELSE
    RAISE EXCEPTION 'CONTRATO_NO_APROBABLE|Modalidad de venta no admitida.';
  END IF;

  UPDATE public.ven_contratos
  SET id_estado_contrato=v_id_estado_contrato_vigente,
      fecha_firma=p_fecha_firma,
      fecha_inicio_vigencia=p_fecha_firma,
      observaciones=concat('Firma revisada; aprobacion usuario ',p_actor::text),
      fecha_actualizacion=now()
  WHERE id_contrato=p_contrato;

  UPDATE public.ven_ventas
  SET id_estado_venta=v_id_estado_venta_contratada,
      fecha_actualizacion=now()
  WHERE id_venta=v_venta;

  UPDATE public.inm_lotes
  SET id_estado_lote=v_id_estado_lote_vendido,
      fecha_actualizacion=now()
  WHERE id_lote=v_lote;

  INSERT INTO public.inm_lotes_historial_estado(
    id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario
  ) VALUES(
    v_lote,v_id_estado_lote_actual,v_id_estado_lote_vendido,
    left('Venta contratada '||v_codigo_venta,255),now(),p_actor
  );

  UPDATE public.crm_prospectos
  SET id_estado_prospecto=v_id_estado_prospecto_convertido,
      fecha_conversion=now(),fecha_actualizacion=now()
  WHERE id_prospecto=v_prospecto;

  IF v_modalidad='FINANCIADA' THEN
    v_primer_vencimiento:=(p_fecha_firma + interval '1 month')::date;

    UPDATE public.pag_planes_pago
    SET id_estado_plan_pago=v_id_estado_plan_activo,
        fecha_inicio=p_fecha_firma,
        fecha_primera_cuota=v_primer_vencimiento,
        descripcion_condiciones=CASE
          WHEN descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
            OR descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
            OR descripcion_condiciones LIKE 'FRANCES_POLITICA_V%'
            THEN descripcion_condiciones
          ELSE 'Plan activo desde firma contractual validada'
        END,
        fecha_actualizacion=now()
    WHERE id_plan_pago=v_plan;

    INSERT INTO public.pag_planes_pago_historial_estado(
      id_plan_pago,id_estado_anterior,id_estado_nuevo,
      fecha_cambio,motivo,id_usuario_cambio
    )
    SELECT v_plan,e.id_estado_plan_pago,v_id_estado_plan_activo,
           now(),'Activacion por aprobacion de contrato '||v_codigo_contrato,p_actor
    FROM public.cfg_estados_plan_pago e
    WHERE e.codigo='PENDIENTE' AND e.activo=true;


    IF EXISTS(
      SELECT 1 FROM public.pag_planes_pago
      WHERE id_plan_pago=v_plan AND (descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
        OR descripcion_condiciones LIKE 'FRANCES_POLITICA_V%')
    ) THEN
      SELECT monto_venta,monto_inicial,monto_reserva_aplicada,
             id_politica_financiera,descripcion_condiciones LIKE 'FRANCES_POLITICA_V%'
      INTO STRICT v_precio_base,v_inicial_adicional,v_reserva_base,
                  v_id_politica,v_es_politica_versionada
      FROM public.pag_planes_pago WHERE id_plan_pago=v_plan;
      IF v_es_politica_versionada THEN
        IF v_id_politica IS NULL THEN
          RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|Sin versión contractual congelada.';
        END IF;
        v_programado:=public.fn_fin_simular_frances_politica_v1(
          v_precio_base,v_reserva_base,v_inicial_adicional+v_reserva_base,
          v_num_cuotas,v_id_politica,p_fecha_firma);
      ELSE
        v_programado:=public.fn_crm_generar_cronograma_frances_v2(
          v_precio_base,v_reserva_base,v_inicial_adicional,
          v_num_cuotas,p_fecha_firma);
      END IF;
      IF (v_programado->>'capitalFinanciado')::numeric<>v_capital
         OR (v_programado->>'interesTotal')::numeric<>COALESCE(v_interes_previsto,0)
         OR (v_programado->>'fechaPrimeraCuota')::date<>v_primer_vencimiento
         OR jsonb_array_length(v_programado->'items')<>v_num_cuotas
      THEN
        RAISE EXCEPTION 'PLAN_INCONSISTENTE|Cronograma definitivo distinto al plan firmado.';
      END IF;
      FOR v_i IN 1..v_num_cuotas LOOP
        v_fila_programada:=v_programado->'items'->(v_i-1);
        INSERT INTO public.pag_cuotas(
          id_plan_pago,id_estado_cuota,numero_cuota,
          fecha_vencimiento,monto_capital,monto_interes,
          monto_cuota,observaciones
        ) VALUES(
          v_plan,v_id_estado_cuota_pendiente,v_i,
          (v_fila_programada->>'fechaVencimiento')::date,
          (v_fila_programada->>'capital')::numeric,
          (v_fila_programada->>'interes')::numeric,
          (v_fila_programada->>'cuota')::numeric,
          'Cuota generada por contrato firmado - sistema frances V2'
        );
        v_cuotas_creadas:=v_cuotas_creadas+1;
      END LOOP;
      v_interes_acumulado:=(v_programado->>'interesTotal')::numeric;
      v_saldo_restante:=0;
    ELSE
    v_cuota_base:=trunc(v_capital/v_num_cuotas,2);
    SELECT
      (pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
       OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
        OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'),
      (pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'),
      CASE
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V1%'
          OR pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_10_V2%'
          THEN 10::numeric/12
        WHEN pp.descripcion_condiciones LIKE 'FRANCES_ANUAL_FIJA_5_V1%'
          OR pp.descripcion_condiciones LIKE 'ALEMAN_ANUAL_FIJA_5_V1%'
          THEN 5::numeric/12
        ELSE coalesce(v_tasa_mensual,0)
      END
    INTO v_es_frances,v_frances_v2,v_tasa_aplicada
    FROM public.pag_planes_pago pp WHERE pp.id_plan_pago=v_plan;
    IF v_es_frances THEN
      v_cuota_francesa:=CASE WHEN v_frances_v2 THEN round(v_capital*(10::numeric/1200)*power(1+(10::numeric/1200),v_num_cuotas)/(power(1+(10::numeric/1200),v_num_cuotas)-1),2) ELSE round(
          v_capital*(v_tasa_aplicada/100)*
          power(1+(v_tasa_aplicada/100),v_num_cuotas)/
          (power(1+(v_tasa_aplicada/100),v_num_cuotas)-1),2) END;
    END IF;
    v_saldo_restante:=v_capital;
    v_interes_acumulado:=0;

    FOR v_i IN 1..v_num_cuotas LOOP
      IF v_es_frances THEN
        v_interes_cuota:=CASE WHEN v_frances_v2 THEN round(v_saldo_restante*10/1200,2) ELSE round(v_saldo_restante*v_tasa_aplicada/100,2) END;
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_saldo_restante
          ELSE v_cuota_francesa-v_interes_cuota
        END;
      ELSE
        v_importe_cuota:=CASE
          WHEN v_i=v_num_cuotas THEN v_capital-v_cuota_base*(v_num_cuotas-1)
          ELSE v_cuota_base
        END;
      END IF;

      IF v_importe_cuota <= 0 THEN
        RAISE EXCEPTION 'PLAN_INCONSISTENTE|Importe de cuota invalido.';
      END IF;

      v_interes_cuota:=CASE WHEN v_frances_v2 THEN round(v_saldo_restante*10/1200,2) ELSE round(v_saldo_restante*v_tasa_aplicada/100,2) END;
      v_saldo_restante:=round(v_saldo_restante-v_importe_cuota,2);
      v_interes_acumulado:=v_interes_acumulado+v_interes_cuota;

      INSERT INTO public.pag_cuotas(
        id_plan_pago,id_estado_cuota,numero_cuota,
        fecha_vencimiento,monto_capital,monto_interes,
        monto_cuota,observaciones
      ) VALUES (
        v_plan,v_id_estado_cuota_pendiente,v_i,
        (p_fecha_firma + make_interval(months=>v_i))::date,
        v_importe_cuota,v_interes_cuota,v_importe_cuota+v_interes_cuota,
        'Cuota generada por contrato firmado'
      );
      v_cuotas_creadas:=v_cuotas_creadas+1;
    END LOOP;

    END IF;
    IF v_interes_acumulado<>coalesce(v_interes_previsto,0)
       OR v_saldo_restante<>0 THEN
      RAISE EXCEPTION 'PLAN_INCONSISTENTE|Intereses del cronograma no coinciden con el plan pactado.';
    END IF;
  END IF;

  UPDATE public.ven_contratos_archivos
  SET observaciones='Documento firmado revisado y aprobado manualmente',
      fecha_documento=(p_fecha_firma::timestamp AT TIME ZONE 'UTC'),
      fecha_actualizacion=now()
  WHERE id_contrato_archivo=p_archivo;

  INSERT INTO public.ven_contratos_aprobaciones(
    id_contrato,id_contrato_archivo,id_usuario_aprobacion,
    fecha_firma,firma_revisada,observaciones
  ) VALUES(
    p_contrato,p_archivo,p_actor,p_fecha_firma,true,btrim(p_observaciones)
  ) RETURNING id_aprobacion INTO v_aprobacion;

  SELECT id_tipo_seguimiento INTO v_id_tipo_seguimiento
  FROM public.cfg_tipos_seguimiento WHERE codigo='OTRO' AND activo=true;

  IF v_id_tipo_seguimiento IS NOT NULL THEN
    INSERT INTO public.crm_seguimientos(
      id_prospecto,id_tipo_seguimiento,asunto,detalle,resultado,
      requiere_seguimiento,id_usuario_registro
    ) VALUES(
      v_prospecto,v_id_tipo_seguimiento,
      'Firma contractual aprobada',
      'Contrato '||v_codigo_contrato||', venta '||v_codigo_venta||
      ', archivo '||p_archivo::text||'; aprobado por usuario '||p_actor::text,
      'Comprador convertido',false,p_actor
    );
  END IF;

  -- El credito del pago es atomico con la firma contractual.
  v_pago_separacion := public.sp_crm_aplicar_separacion_a_venta_v1(p_actor,v_venta);

  RETURN jsonb_build_object(
    'success',true,
    'pagoSeparacion',v_pago_separacion,
    'idContrato',p_contrato,'codigoContrato',v_codigo_contrato,
    'idVenta',v_venta,'codigoVenta',v_codigo_venta,
    'idContratoArchivo',p_archivo,'idAprobacion',v_aprobacion,
    'idProspecto',v_prospecto,'idLote',v_lote,
    'estadoContrato','VIGENTE','estadoVenta','CONTRATADA',
    'estadoLote','VENDIDO','esComprador',true,
    'idPlanPago',v_plan,'cuotasGeneradas',v_cuotas_creadas,
    'mensaje','Contrato aprobado y prospecto convertido a comprador.'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_listar_contratos_pendientes_v6(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_busqueda text := NULLIF(btrim(p_busqueda), '');
    v_resultado jsonb;
BEGIN
    IF p_actor IS NULL OR p_actor <= 0
       OR NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.view'),false)
    THEN
        RAISE EXCEPTION 'DENEGADO|Se requiere sales.view.';
    END IF;

    IF p_pagina IS NULL OR p_pagina < 1 OR p_pagina > 100000
       OR p_tamano IS NULL OR p_tamano < 1 OR p_tamano > 100
       OR length(p_busqueda)>120
    THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Paginacion o filtro invalido.';
    END IF;

    WITH base AS (
        SELECT
            c.id_contrato, c.codigo AS codigo_contrato,
            v.id_venta, v.codigo AS codigo_venta,
            v.fecha_venta, v.precio_venta, v.id_lote,
            l.codigo AS codigo_lote,
            pro.id_proyecto, pro.nombre AS nombre_proyecto,
            COALESCE(comprador.nombre_completo,'Sin titular') AS comprador,
            archivo.id_contrato_archivo AS id_archivo_vigente,
            archivo.nombre_archivo_original AS nombre_archivo_vigente,
            ec.codigo AS estado_contrato,
            ev.codigo AS estado_venta
        FROM public.ven_contratos c
        JOIN public.ven_ventas v ON v.id_venta=c.id_venta
        JOIN public.cfg_estados_contrato ec
            ON ec.id_estado_contrato=c.id_estado_contrato
        JOIN public.cfg_estados_venta ev
            ON ev.id_estado_venta=v.id_estado_venta
        JOIN public.inm_lotes l ON l.id_lote=v.id_lote
        JOIN public.inm_proyectos pro ON pro.id_proyecto=l.id_proyecto
        LEFT JOIN LATERAL (
            SELECT NULLIF(btrim(
                concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)
            ),'') AS nombre_completo
            FROM public.ven_ventas_clientes vc
            JOIN public.crm_clientes cli ON cli.id_cliente=vc.id_cliente
            JOIN public.core_personas p ON p.id_persona=cli.id_persona
            WHERE vc.id_venta=v.id_venta AND vc.titular=true
            ORDER BY vc.id_venta_cliente DESC
            LIMIT 1
        ) comprador ON true
        LEFT JOIN LATERAL (
            SELECT a.id_contrato_archivo,a.nombre_archivo_original
            FROM public.ven_contratos_archivos a
            WHERE a.id_contrato=c.id_contrato AND a.vigente=true
            ORDER BY a.numero_version DESC
            LIMIT 1
        ) archivo ON true
        WHERE ec.codigo='PENDIENTE_FIRMA'
          AND ev.codigo='PENDIENTE'
          AND c.fecha_firma IS NULL
          AND v.codigo LIKE 'VTA-PND-%'
          AND c.codigo LIKE 'CON-PND-%'
    ),
    filtrado AS (
        SELECT *
        FROM base b
        WHERE v_busqueda IS NULL
           OR b.codigo_contrato ILIKE '%'||v_busqueda||'%'
           OR b.codigo_venta ILIKE '%'||v_busqueda||'%'
           OR b.codigo_lote ILIKE '%'||v_busqueda||'%'
           OR b.comprador ILIKE '%'||v_busqueda||'%'
    ),
    paginada AS (
        SELECT *
        FROM filtrado
        ORDER BY fecha_venta DESC,id_venta DESC,id_contrato DESC
        LIMIT p_tamano
        OFFSET (p_pagina-1)*p_tamano
    )
    SELECT jsonb_build_object(
        'items',COALESCE(
            (SELECT jsonb_agg(jsonb_build_object(
                'idContrato',t.id_contrato,
                'codigoContrato',t.codigo_contrato,
                'idVenta',t.id_venta,
                'codigoVenta',t.codigo_venta,
                'fechaVenta',t.fecha_venta,
                'montoVenta',t.precio_venta,
                'idLote',t.id_lote,
                'codigoLote',t.codigo_lote,
                'idProyecto',t.id_proyecto,
                'nombreProyecto',t.nombre_proyecto,
                'comprador',t.comprador,
                'estadoContrato',t.estado_contrato,
                'estadoVenta',t.estado_venta,
                'habilitadoFinanzas',sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(t.id_venta),
                'tieneEvidencia',t.id_archivo_vigente IS NOT NULL,
                'idArchivoVigente',t.id_archivo_vigente,
                'nombreArchivoVigente',t.nombre_archivo_vigente
            ) ORDER BY t.fecha_venta DESC,t.id_venta DESC,t.id_contrato DESC)
             FROM paginada t),'[]'::jsonb),
        'total',(SELECT count(*) FROM filtrado),
        'pagina',p_pagina,
        'tamano',p_tamano
    ) INTO v_resultado;

    RETURN v_resultado;
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_autorizar_carga_anexo_contrato_v1(p_actor bigint, p_contrato bigint, p_tipo_anexo character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_contexto jsonb;
  v_estado_contrato varchar;
  v_estado_venta varchar;
BEGIN
  IF p_actor IS NULL OR p_actor<=0 OR p_contrato IS NULL OR p_contrato<=0
     OR p_tipo_anexo IS NULL OR p_tipo_anexo NOT IN ('PLANO_LOTE','MEMORIA_DESCRIPTIVA') THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Actor, contrato o tipo de anexo invalido.';
  END IF;

  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.edit'),false) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere sales.edit.';
  END IF;

  -- Reutiliza el permiso sales.view y el alcance a la venta del actor.
  v_contexto := public.sp_crm_listar_anexos_contrato_v1(p_actor,p_contrato);

  SELECT ec.codigo,ev.codigo
  INTO v_estado_contrato,v_estado_venta
  FROM public.ven_contratos c
  JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=c.id_estado_contrato
  JOIN public.ven_ventas v ON v.id_venta=c.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  WHERE c.id_contrato=p_contrato;

  IF v_estado_contrato NOT IN ('PENDIENTE_FIRMA','VIGENTE')
     OR v_estado_venta NOT IN ('PENDIENTE','CONTRATADA') THEN
    RAISE EXCEPTION 'CONTRATO_NO_EDITABLE|La venta o contrato no admite anexos.';
  END IF;

  IF v_estado_venta='PENDIENTE' AND NOT sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1((v_contexto->>'idVenta')::bigint)
  THEN RAISE EXCEPTION 'PAGO_NO_CONCILIADO|Debe completarse la validación financiera antes de cargar documentos contractuales.'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets
    WHERE id='contratos-firmados-private'
      AND public=false
      AND file_size_limit=10485760
      AND allowed_mime_types=ARRAY['application/pdf']::text[]
  ) THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Bucket privado de PDF no configurado.';
  END IF;

  RETURN jsonb_build_object(
    'autorizado',true,
    'idContrato',p_contrato,
    'codigoContrato',v_contexto->>'codigoContrato',
    'idVenta',(v_contexto->>'idVenta')::bigint,
    'tipoAnexo',p_tipo_anexo,
    'bucket','contratos-firmados-private',
    'prefijo','anexos/'||p_contrato::text||'/'||p_tipo_anexo||'/',
    'tipoMime','application/pdf',
    'maxBytes',10485760,
    'mensaje','Carga privada de anexo autorizada; aun no registrado.'
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_crm_registrar_venta_pendiente_v14(p_actor bigint, p_prospecto bigint, p_lote bigint, p_modalidad character varying, p_monto_total numeric, p_monto_inicial numeric, p_numero_cuotas integer, p_tasa_mensual_pct numeric, p_observaciones text, p_datos jsonb, p_pago jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_id_politica_esperada bigint;
 v_persona bigint; v_origen integer; v_doc_tipo integer; v_asignado bigint; v_nuevo_asesor bigint;
 v_nombre text; v_paterno text; v_materno text; v_email text; v_telefono text;
 v_doc text; v_tipo text; v_direccion text; v_motivo text; v_mensaje text;
 v_proyecto bigint; v_contacto_id bigint; v_doc_id bigint; v_dir_id bigint;
 v_valor text; v_verificado boolean; v_actual_tipo integer;
 v_cantidad_documentos integer;
 v_resultado jsonb; v_tipo_contacto integer;
 v_metodo text; v_id_metodo integer; v_requiere_numero boolean;
 v_numero_operacion text; v_archivos jsonb; v_archivo jsonb;
 v_key text; v_nombre_archivo text; v_mime text; v_size bigint;
 v_archivos_vistos text[]:='{}'::text[];
 v_cantidad integer; v_id_venta bigint; v_monto_objetivo numeric;
 v_estado_civil text; v_conyuge jsonb;
 v_conyuge_nombres text; v_conyuge_paterno text;
 v_conyuge_materno text; v_conyuge_telefono text;
 v_conyuge_correo text; v_conyuge_tipo text;
 v_conyuge_documento text;
 v_referencia text; v_pais text; v_departamento text;
 v_provincia text; v_distrito text;
 v_id_pais bigint; v_id_departamento bigint; v_id_provincia bigint; v_id_distrito bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
    OR NOT coalesce(public.fn_crm_puede_consultar_prospecto(p_actor,p_prospecto),false)
 THEN RAISE EXCEPTION 'DENEGADO|No puede registrar esta venta.'; END IF;
 IF p_pago IS NULL OR jsonb_typeof(p_pago)<>'object' THEN
   RAISE EXCEPTION 'PAGO_INVALIDO|Seleccione método de pago y adjunte los comprobantes necesarios.';
 END IF;
 v_metodo:=upper(trim(coalesce(p_pago->>'metodoPago','')));
 SELECT id_metodo_pago,requiere_numero_operacion
  INTO v_id_metodo,v_requiere_numero
 FROM public.cfg_metodos_pago WHERE codigo=v_metodo AND activo;
 IF v_id_metodo IS NULL THEN
   RAISE EXCEPTION 'METODO_PAGO_INVALIDO|Seleccione un método de pago activo.';
 END IF;
 v_numero_operacion:=trim(coalesce(p_pago->>'numeroOperacion',''));
 IF length(v_numero_operacion)>80 OR
    (v_requiere_numero AND v_numero_operacion='')
 THEN RAISE EXCEPTION 'OPERACION_REQUERIDA|Indique el número de operación del pago.';
 END IF;
 v_archivos:=p_pago->'comprobantes';
 IF v_archivos IS NULL OR jsonb_typeof(v_archivos)<>'array'
 THEN RAISE EXCEPTION 'ARCHIVOS_INVALIDOS|Se esperaba lista de comprobantes.';
 END IF;
 v_cantidad:=jsonb_array_length(v_archivos);
 IF v_cantidad>8 OR (v_metodo<>'EFECTIVO' AND v_cantidad=0)
 THEN RAISE EXCEPTION 'VOUCHER_REQUERIDO|Adjunte de 1 a 8 comprobantes, excepto si paga en efectivo.';
 END IF;
 FOR v_archivo IN SELECT value FROM jsonb_array_elements(v_archivos) LOOP
   v_key:=coalesce(v_archivo->>'claveArchivo','');
   v_nombre_archivo:=coalesce(v_archivo->>'nombreArchivo','');
   v_mime:=coalesce(v_archivo->>'tipoMime','');
   IF coalesce(v_archivo->>'tamanioBytes','') !~ '^[0-9]+$' THEN
     RAISE EXCEPTION 'ARCHIVO_INVALIDO|Tamaño de comprobante inválido.';
   END IF;
   v_size:=(v_archivo->>'tamanioBytes')::bigint;
   IF v_key !~ ('^ventas/p-'||p_prospecto::text||'/l-'||
       p_lote::text||'/[a-f0-9-]{36}\.(pdf|jpg|png|webp)$')
      OR v_nombre_archivo='' OR length(v_nombre_archivo)>255
      OR v_mime NOT IN('application/pdf','image/jpeg','image/png','image/webp')
      OR v_size<1 OR v_size>5242880 OR v_key=ANY(v_archivos_vistos)
      OR EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes WHERE clave_archivo=v_key)
   THEN RAISE EXCEPTION 'ARCHIVO_INVALIDO|Referencia de comprobante inválida o duplicada.';
   END IF;
   IF NOT EXISTS (
      SELECT 1 FROM storage.objects obj WHERE obj.bucket_id='vouchers-ventas-private'
       AND obj.name=v_key AND obj.metadata->>'mimetype'=v_mime
       AND (obj.metadata->>'size') ~ '^[0-9]+$'
       AND (obj.metadata->>'size')::bigint=v_size
   ) THEN RAISE EXCEPTION 'VOUCHER_NO_CARGADO|Archivo no encontrado o distinto del enviado.';
   END IF;
   v_archivos_vistos:=array_append(v_archivos_vistos,v_key);
 END LOOP;

 IF p_datos IS NULL OR jsonb_typeof(p_datos)<>'object'
    OR (p_datos->>'idProspecto') IS DISTINCT FROM p_prospecto::text
 THEN RAISE EXCEPTION 'DATOS_COMPRADOR_REQUERIDOS|Revise los datos del cliente antes de registrar.'; END IF;
 IF p_datos->'identidadVerificada' IS DISTINCT FROM 'true'::jsonb THEN
  RAISE EXCEPTION 'IDENTIDAD_NO_VERIFICADA|Debe confirmar el cotejo del documento del comprador.';
 END IF;
 PERFORM 1 FROM public.inm_lotes WHERE id_lote=p_lote FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'LOTE_NO_DISPONIBLE|Lote inexistente.'; END IF;
 -- Esta confirmación queda vinculada exactamente a la política aceptada.
 PERFORM 1 FROM public.cfg_fin_politica_activa WHERE id=1 FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'POLITICA_NO_DISPONIBLE|No hay política activa.'; END IF;
 IF coalesce(p_pago->>'idPoliticaEsperada','') !~ '^[1-9][0-9]{0,17}$' THEN
   RAISE EXCEPTION 'POLITICA_REQUERIDA|Actualice el formulario y confirme nuevamente las condiciones.';
 END IF;
 v_id_politica_esperada:=(p_pago->>'idPoliticaEsperada')::bigint;
 IF v_id_politica_esperada IS DISTINCT FROM
      (public.fn_fin_politica_para_venta_v1(p_prospecto,p_lote)->>'idPolitica')::bigint THEN
   RAISE EXCEPTION 'POLITICA_CAMBIO|La política cambió: revise cuotas e intereses antes de confirmar.';
 END IF;
 SELECT id_persona INTO STRICT v_persona FROM public.crm_prospectos
 WHERE id_prospecto=p_prospecto AND activo FOR UPDATE;
 PERFORM 1 FROM public.core_personas
 WHERE id_persona=v_persona AND activo FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'PERSONA_INVALIDA|La persona no esta activa.'; END IF;

 v_nombre:=btrim(coalesce(p_datos->>'nombres',''));
 v_paterno:=btrim(coalesce(p_datos->>'apellidoPaterno',''));
 v_materno:=btrim(coalesce(p_datos->>'apellidoMaterno',''));
 v_email:=lower(btrim(coalesce(p_datos->>'correo','')));
 v_telefono:=btrim(coalesce(p_datos->>'telefono',''));
 v_tipo:=upper(btrim(coalesce(p_datos->>'tipoDocumento','')));
 v_doc:=upper(btrim(coalesce(p_datos->>'numeroDocumento','')));
 v_direccion:=btrim(coalesce(p_datos->>'direccion',''));
 v_referencia:=btrim(coalesce(p_datos->>'referencia',''));
 v_motivo:=btrim(coalesce(p_datos->>'motivoContacto',''));
 v_mensaje:=btrim(coalesce(p_datos->>'mensaje',''));
 IF v_nombre !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
    OR length(v_nombre)<2 OR length(v_nombre)>120
    OR v_paterno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
    OR length(v_paterno)<2 OR length(v_paterno)>80
    OR (v_materno<>'' AND
       (v_materno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_materno)>80))
    OR length(concat_ws(' ',v_nombre,v_paterno,nullif(v_materno,'')))>150
    OR v_email !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$'
    OR length(v_email)>180 OR v_telefono !~ '^([0-9]{7,15}|\+[1-9][0-9]{6,14})$'
    OR length(v_direccion)=0 OR length(v_direccion)>255
    OR length(v_referencia)>255 OR length(v_motivo)>150
    OR length(v_mensaje)>4000
 THEN RAISE EXCEPTION 'DATOS_COMPRADOR_INVALIDOS|Revise los datos personales, contacto y dirección del comprador.'; END IF;
 IF NOT (CASE v_tipo
   WHEN 'DNI' THEN v_doc ~ '^[0-9]{8}$'
   WHEN 'RUC' THEN v_doc ~ '^[0-9]{11}$'
   WHEN 'CE' THEN v_doc ~ '^[0-9]{9,12}$'
   WHEN 'PASAPORTE' THEN v_doc ~ '^[A-Z0-9]{6,20}$'
   ELSE false END)
 THEN RAISE EXCEPTION 'DOCUMENTO_INVALIDO|El documento no cumple el formato indicado.'; END IF;
 SELECT id_tipo_documento INTO v_doc_tipo FROM public.cfg_tipos_documento
 WHERE codigo=v_tipo AND activo;
 SELECT id_origen_prospecto INTO v_origen FROM public.cfg_origenes_prospecto
 WHERE codigo=p_datos->>'origenCodigo' AND activo;
 IF v_doc_tipo IS NULL OR v_origen IS NULL
 THEN RAISE EXCEPTION 'CATALOGO_INVALIDO|Documento u origen no valido.'; END IF;
 IF coalesce(p_datos->>'idProyectoInteres','') !~ '^[0-9]+$'
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|Seleccione un proyecto.'; END IF;
 v_proyecto:=(p_datos->>'idProyectoInteres')::bigint;
 IF NOT EXISTS(SELECT 1 FROM public.inm_proyectos WHERE id_proyecto=v_proyecto AND activo)
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|Proyecto inactivo o inexistente.'; END IF;
 -- Evita registrar la adquisición bajo un interés de proyecto distinto al lote real.
 IF v_proyecto IS DISTINCT FROM (SELECT l.id_proyecto FROM public.inm_lotes l WHERE l.id_lote=p_lote AND l.activo)
 THEN RAISE EXCEPTION 'PROYECTO_INVALIDO|La ficha contractual no coincide con el proyecto del lote.'; END IF;

 -- Un cambio en documentos/contactos verificados requiere su flujo formal de evidencias.
 SELECT d.id_persona_documento,d.id_tipo_documento,d.numero_documento,d.verificado
 INTO v_doc_id,v_actual_tipo,v_valor,v_verificado
 FROM public.core_personas_documentos d
 WHERE d.id_persona=v_persona AND d.activo
 ORDER BY d.principal DESC,d.id_persona_documento DESC LIMIT 1 FOR UPDATE;
 IF v_doc_id IS NOT NULL AND
     (v_actual_tipo<>v_doc_tipo OR upper(btrim(v_valor))<>v_doc) THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'DOCUMENTO_VERIFICADO|El cambio requiere revision documental con evidencias.';
   END IF;
   UPDATE public.core_personas_documentos SET
     id_tipo_documento=v_doc_tipo,numero_documento=v_doc,verificado=false,
     fecha_actualizacion=now()
   WHERE id_persona_documento=v_doc_id;
 ELSIF v_doc_id IS NULL THEN
   INSERT INTO public.core_personas_documentos(
     id_persona,id_tipo_documento,numero_documento,principal,verificado
   ) VALUES(v_persona,v_doc_tipo,v_doc,true,false);
 END IF;

 -- El cotejo expreso de identidad se guarda atomicamente con la venta pendiente.
 SELECT count(*) INTO v_cantidad_documentos FROM public.core_personas_documentos d
 WHERE d.id_persona=v_persona AND d.principal IS TRUE AND d.activo IS TRUE
  AND d.id_tipo_documento=v_doc_tipo AND upper(btrim(d.numero_documento))=v_doc;
 IF v_cantidad_documentos <> 1 OR EXISTS (
  SELECT 1 FROM public.core_personas_documentos d
  WHERE d.id_persona<>v_persona AND d.id_tipo_documento=v_doc_tipo
   AND upper(btrim(d.numero_documento))=v_doc
 ) THEN
  RAISE EXCEPTION 'IDENTIDAD_NO_APTA|Documento principal ambiguo, duplicado o inconsistente.';
 END IF;
 UPDATE public.core_personas_documentos SET verificado=TRUE,fecha_actualizacion=now()
 WHERE id_persona=v_persona AND principal IS TRUE AND activo IS TRUE
  AND id_tipo_documento=v_doc_tipo AND upper(btrim(numero_documento))=v_doc;

 SELECT id_tipo_contacto INTO STRICT v_tipo_contacto FROM public.cfg_tipos_contacto
 WHERE codigo='EMAIL' AND activo;
 SELECT id_persona_contacto,valor,verificado INTO v_contacto_id,v_valor,v_verificado
 FROM public.core_personas_contactos
 WHERE id_persona=v_persona AND id_tipo_contacto=v_tipo_contacto AND activo
 ORDER BY principal DESC,id_persona_contacto DESC LIMIT 1 FOR UPDATE;
 IF v_contacto_id IS NOT NULL AND lower(btrim(v_valor))<>v_email THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'CORREO_VERIFICADO|El cambio de correo requiere confirmacion de identidad.';
   END IF;
   UPDATE public.core_personas_contactos SET valor=v_email,verificado=false,
      fecha_actualizacion=now() WHERE id_persona_contacto=v_contacto_id;
 ELSIF v_contacto_id IS NULL THEN
   INSERT INTO public.core_personas_contactos(
     id_persona,id_tipo_contacto,valor,principal,verificado,permite_notificaciones)
   VALUES(v_persona,v_tipo_contacto,v_email,true,false,false);
 END IF;

 SELECT id_tipo_contacto INTO STRICT v_tipo_contacto FROM public.cfg_tipos_contacto
 WHERE codigo='CELULAR' AND activo;
 v_contacto_id:=NULL;v_valor:=NULL;v_verificado:=NULL;
 SELECT id_persona_contacto,valor,verificado INTO v_contacto_id,v_valor,v_verificado
 FROM public.core_personas_contactos
 WHERE id_persona=v_persona AND id_tipo_contacto=v_tipo_contacto AND activo
 ORDER BY principal DESC,id_persona_contacto DESC LIMIT 1 FOR UPDATE;
 IF v_contacto_id IS NOT NULL AND regexp_replace(v_valor,'[ ()-]','','g')<>v_telefono THEN
   IF v_verificado THEN
     RAISE EXCEPTION 'TELEFONO_VERIFICADO|El cambio de telefono requiere verificacion.';
   END IF;
   UPDATE public.core_personas_contactos SET valor=v_telefono,verificado=false,
      fecha_actualizacion=now() WHERE id_persona_contacto=v_contacto_id;
 ELSIF v_contacto_id IS NULL THEN
   INSERT INTO public.core_personas_contactos(
     id_persona,id_tipo_contacto,valor,principal,verificado,permite_notificaciones)
   VALUES(v_persona,v_tipo_contacto,v_telefono,true,false,false);
 END IF;

 -- Resolver jerarquía real desde el catálogo de ubicaciones:
 IF coalesce(p_datos->>'idPais','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idDepartamento','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idProvincia','') !~ '^[0-9]+$'
    OR coalesce(p_datos->>'idDistrito','') !~ '^[0-9]+$'
 THEN
   RAISE EXCEPTION 'UBICACION_INVALIDA|Seleccione país, departamento, provincia y distrito.';
 END IF;
 v_id_pais:=(p_datos->>'idPais')::bigint;
 v_id_departamento:=(p_datos->>'idDepartamento')::bigint;
 v_id_provincia:=(p_datos->>'idProvincia')::bigint;
 v_id_distrito:=(p_datos->>'idDistrito')::bigint;

 SELECT pais.nombre,dep.nombre,prov.nombre,dist.nombre
 INTO v_pais,v_departamento,v_provincia,v_distrito
 FROM public.cfg_ubicaciones_geograficas pais
 JOIN public.cfg_ubicaciones_geograficas dep
   ON dep.id_ubicacion_padre=pais.id_ubicacion
 JOIN public.cfg_ubicaciones_geograficas prov
   ON prov.id_ubicacion_padre=dep.id_ubicacion
 JOIN public.cfg_ubicaciones_geograficas dist
   ON dist.id_ubicacion_padre=prov.id_ubicacion
 WHERE pais.id_ubicacion=v_id_pais AND pais.tipo='PAIS'
   AND pais.pais_iso2='PE'
   AND dep.id_ubicacion=v_id_departamento AND dep.tipo='DEPARTAMENTO'
   AND prov.id_ubicacion=v_id_provincia AND prov.tipo='PROVINCIA'
   AND dist.id_ubicacion=v_id_distrito AND dist.tipo='DISTRITO'
   AND pais.activo AND dep.activo AND prov.activo AND dist.activo
   AND pais.estado_verificacion='VALIDADO'
   AND dep.estado_verificacion='VALIDADO'
   AND prov.estado_verificacion='VALIDADO'
   AND dist.estado_verificacion='VALIDADO';
 IF NOT FOUND THEN
   RAISE EXCEPTION 'UBICACION_INVALIDA|La ubicación no corresponde a la jerarquía seleccionada.';
 END IF;

 -- Estado civil solicitado para la preparación contractual.
 v_estado_civil:=upper(trim(coalesce(p_datos->>'estadoCivil','')));
 IF v_estado_civil NOT IN ('SOLTERO','CASADO','DIVORCIADO','VIUDO') THEN
    RAISE EXCEPTION 'ESTADO_CIVIL_INVALIDO|Seleccione un estado civil válido.';
 END IF;
 IF v_estado_civil='CASADO' THEN
    v_conyuge:=p_datos->'conyuge';
    IF v_conyuge IS NULL OR jsonb_typeof(v_conyuge)<>'object' THEN
      RAISE EXCEPTION 'CONYUGE_REQUERIDO|Complete la información del cónyuge.';
    END IF;
    v_conyuge_nombres:=trim(coalesce(v_conyuge->>'nombres',''));
    v_conyuge_paterno:=trim(coalesce(v_conyuge->>'apellidoPaterno',''));
    v_conyuge_materno:=trim(coalesce(v_conyuge->>'apellidoMaterno',''));
    v_conyuge_telefono:=trim(coalesce(v_conyuge->>'telefono',''));
    v_conyuge_correo:=lower(trim(coalesce(v_conyuge->>'correo','')));
    v_conyuge_tipo:=upper(trim(coalesce(v_conyuge->>'tipoDocumento','')));
    v_conyuge_documento:=upper(trim(coalesce(v_conyuge->>'numeroDocumento','')));
    IF v_conyuge_nombres !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_conyuge_nombres)<2 OR length(v_conyuge_nombres)>120
       OR v_conyuge_paterno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'
       OR length(v_conyuge_paterno)<2 OR length(v_conyuge_paterno)>80
       OR (v_conyuge_materno<>'' AND (length(v_conyuge_materno)>80 OR
          v_conyuge_materno !~ '^[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+([ -][A-Za-zÁÉÍÓÚÜÑáéíóúüñ]+)*$'))
       OR v_conyuge_telefono !~ '^([0-9]{7,15}|\+[1-9][0-9]{6,14})$'
       OR v_conyuge_correo !~ '^[a-z0-9._%+\-]+@[a-z0-9.\-]+\.[a-z]{2,}$'
       OR length(v_conyuge_correo)>180
       OR NOT (CASE v_conyuge_tipo
         WHEN 'DNI' THEN v_conyuge_documento ~ '^[0-9]{8}$'
         WHEN 'RUC' THEN v_conyuge_documento ~ '^[0-9]{11}$'
         WHEN 'CE' THEN v_conyuge_documento ~ '^[0-9]{9,12}$'
         WHEN 'PASAPORTE' THEN v_conyuge_documento ~ '^[A-Z0-9]{6,20}$'
         ELSE false END)
       OR (v_conyuge_tipo=v_tipo AND v_conyuge_documento=v_doc)
    THEN
      RAISE EXCEPTION 'CONYUGE_INVALIDO|Revise nombres, contacto y documento del cónyuge.';
    END IF;
 END IF;

 UPDATE public.core_personas SET estado_civil_codigo=v_estado_civil
  WHERE id_persona=v_persona;
 IF v_estado_civil='CASADO' THEN
   INSERT INTO public.core_personas_conyuges(
    id_persona,nombres,apellido_paterno,apellido_materno,
    telefono,correo,tipo_documento,numero_documento,activo,fecha_actualizacion)
   VALUES(v_persona,v_conyuge_nombres,v_conyuge_paterno,nullif(v_conyuge_materno,''),
     v_conyuge_telefono,v_conyuge_correo,v_conyuge_tipo,v_conyuge_documento,true,now())
   ON CONFLICT(id_persona) DO UPDATE SET
     nombres=excluded.nombres,apellido_paterno=excluded.apellido_paterno,
     apellido_materno=excluded.apellido_materno,telefono=excluded.telefono,
     correo=excluded.correo,tipo_documento=excluded.tipo_documento,
     numero_documento=excluded.numero_documento,activo=true,fecha_actualizacion=now();
 ELSE
   UPDATE public.core_personas_conyuges SET activo=false,fecha_actualizacion=now()
   WHERE id_persona=v_persona;
 END IF;

 UPDATE public.core_personas SET nombres=v_nombre,apellido_paterno=v_paterno,
   apellido_materno=nullif(v_materno,''),fecha_actualizacion=now()
 WHERE id_persona=v_persona;

 SELECT id_persona_direccion INTO v_dir_id
 FROM public.core_personas_direcciones WHERE id_persona=v_persona AND activo
 ORDER BY principal DESC,id_persona_direccion DESC LIMIT 1 FOR UPDATE;
 IF v_dir_id IS NOT NULL THEN
   UPDATE public.core_personas_direcciones
   SET direccion=v_direccion,referencia=nullif(v_referencia,''),
       pais=v_pais,departamento=v_departamento,
       provincia=v_provincia,distrito=v_distrito,
       fecha_actualizacion=now()
   WHERE id_persona_direccion=v_dir_id;
 ELSE
   INSERT INTO public.core_personas_direcciones(
     id_persona,tipo,direccion,referencia,pais,departamento,
     provincia,distrito,principal
   ) VALUES(
     v_persona,'DOMICILIO',v_direccion,nullif(v_referencia,''),
     v_pais,v_departamento,v_provincia,v_distrito,true);
 END IF;
 -- En recompra preservar el canal de captación histórico del prospecto original.
 UPDATE public.crm_prospectos SET id_origen_prospecto=v_origen,
   fecha_actualizacion=now()
 WHERE id_prospecto=p_prospecto AND NOT EXISTS (
   SELECT 1 FROM public.cfg_estados_prospecto e
   WHERE e.id_estado_prospecto=crm_prospectos.id_estado_prospecto
     AND e.codigo='CONVERTIDO'
 );
 UPDATE public.crm_prospectos_intereses
   SET fecha_interes=now(),fecha_actualizacion=now()
 WHERE id_prospecto=p_prospecto AND id_proyecto=v_proyecto AND activo;
 IF NOT FOUND THEN
   INSERT INTO public.crm_prospectos_intereses(id_prospecto,id_proyecto,activo)
   VALUES(p_prospecto,v_proyecto,true);
 END IF;

 SELECT id_asesor INTO v_asignado FROM public.com_asignaciones_prospecto
 WHERE id_prospecto_vigente=p_prospecto AND fecha_fin IS NULL LIMIT 1;
 IF p_datos ? 'idAsesor' AND p_datos->>'idAsesor' IS NOT NULL THEN
   IF (p_datos->>'idAsesor') !~ '^[0-9]+$'
   THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Seleccione un asesor valido.'; END IF;
   v_nuevo_asesor:=(p_datos->>'idAsesor')::bigint;
   IF v_nuevo_asesor IS DISTINCT FROM v_asignado THEN
     IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'crm.edit'::varchar),false)
       OR NOT EXISTS(
         SELECT 1 FROM public.seg_usuarios_roles ur JOIN public.seg_roles r ON r.id_rol=ur.id_rol
         WHERE ur.id_usuario=p_actor AND ur.activo AND ur.fecha_revocacion IS NULL AND r.activo
           AND coalesce(public.fn_usuario_tiene_permiso_seguridad(ur.id_usuario,'sales.reassign_advisor'::varchar),false)
       ) THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia o Supervisor comercial pueden reasignar asesor.'; END IF;
     PERFORM public.sp_crm_asignar_asesor_v3(
       p_actor,p_prospecto,v_nuevo_asesor,'Reasignacion durante validacion contractual');
   END IF;
 END IF;

 -- Crear una venta y vincular su cliente en el mismo contexto transaccional.
 v_resultado:=public.sp_crm_registrar_venta_pendiente_v10(
   p_actor,p_prospecto,p_lote,p_modalidad,p_monto_total,
   p_monto_inicial,p_numero_cuotas,p_tasa_mensual_pct,p_observaciones);
 -- El registro sigue siendo pendiente de auditoría; no constituye pago aprobado.
 v_id_venta:=(v_resultado->>'idVenta')::bigint;
 v_monto_objetivo:=CASE WHEN p_modalidad='FINANCIADA'
   THEN (v_resultado->>'montoInicialAdicional')::numeric
   ELSE (v_resultado->>'saldoContado')::numeric END;
 IF v_monto_objetivo IS NULL THEN
   v_monto_objetivo:=p_monto_total-coalesce((v_resultado->>'montoReservaAplicable')::numeric,0);
 END IF;
 IF (v_monto_objetivo>0 AND v_cantidad NOT BETWEEN 1 AND 8) OR (v_monto_objetivo=0 AND v_cantidad<>0) THEN
   RAISE EXCEPTION 'VOUCHER_REQUERIDO|Adjunte comprobantes para cubrir el importe exigido; si no hay pago, no adjunte comprobante.';
 END IF;
 INSERT INTO public.ven_ventas_medios_pago(
   id_venta,id_metodo_pago,numero_operacion,monto_pendiente_revision,
   tipo_abono,id_usuario_registro
 ) VALUES (v_id_venta,v_id_metodo,nullif(v_numero_operacion,''),
   v_monto_objetivo,CASE WHEN p_modalidad='FINANCIADA' THEN 'INICIAL' ELSE 'CONTADO' END,p_actor);
 FOR v_archivo IN SELECT value FROM jsonb_array_elements(v_archivos) LOOP
   INSERT INTO public.ven_ventas_comprobantes(
     id_venta,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes)
   VALUES (v_id_venta,v_archivo->>'claveArchivo',
     v_archivo->>'nombreArchivo',v_archivo->>'tipoMime',
     (v_archivo->>'tamanioBytes')::bigint);
 END LOOP;
 INSERT INTO public.crm_ventas_datos_comprador(
   id_venta,id_prospecto,id_persona,id_usuario_revision,datos_revisados
 ) VALUES(
   (v_resultado->>'idVenta')::bigint,p_prospecto,v_persona,p_actor,
   p_datos||jsonb_build_object('revisadoEn',now(),'modalidad',p_modalidad,
     'idLote',p_lote,'precioVenta',p_monto_total)
 );
 PERFORM public.sp_registrar_auditoria(
  p_actor,'CRM','VERIFICAR_IDENTIDAD_COMPRADOR','core_personas_documentos',
  v_persona::varchar,'EXITOSO',
  'Cotejo de identidad efectuado al registrar la venta pendiente.',
  jsonb_build_object('idPersona',v_persona,'idProspecto',p_prospecto,
   'idVenta',v_id_venta,'tipoDocumento',v_tipo)
 );
 RETURN v_resultado||jsonb_build_object('datosCompradorRevisados',true,'identidadVerificada',true,'habilitadoFinanzas',sgi_finanzas_privado.fn_fin_venta_lista_contrato_v1(v_id_venta),'mensaje','Solicitud registrada. El contrato requiere validación financiera previa.');
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v1(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20,p_proyecto bigint DEFAULT NULL,p_tipo varchar DEFAULT 'TODOS',p_metodo varchar DEFAULT 'TODOS',p_desde date DEFAULT NULL,p_hasta date DEFAULT NULL)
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
 OR (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_tipo IS NULL OR p_tipo NOT IN('TODOS','INICIAL','CONTADO')
 OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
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
    CASE WHEN ob.motivo IS NOT NULL THEN 'OBSERVADO' ELSE (SELECT rev.decision FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text END AS "ultimaDecision",
    coalesce(ob.motivo,(SELECT LEFT(rev.motivo,250) FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text) AS "observacion",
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
  LEFT JOIN LATERAL (SELECT o.motivo FROM sgi_finanzas_privado.venta_observaciones_v1 o WHERE o.id_venta=v.id_venta AND o.observado_en IS NOT NULL AND o.id_comprobante IS NULL AND o.id_desglose IS NULL ORDER BY o.observado_en DESC,o.id_observacion LIMIT 1) ob ON NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes cc WHERE cc.id_venta=v.id_venta)
  WHERE m.estado_revision IN ('PENDIENTE','APROBADO')
    AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v.id_venta)
    AND m.monto_pendiente_revision>0
    AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto)
    AND (p_tipo='TODOS' OR m.tipo_abono=p_tipo)
    AND (p_metodo='TODOS' OR mp.codigo=p_metodo)
    AND (p_desde IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date>=p_desde)
    AND (p_hasta IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date<=p_hasta)
    AND NOT EXISTS (SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rev
      WHERE rev.id_venta=v.id_venta AND rev.id_pago IS NOT NULL)
    AND (NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta)
      OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
        WHERE d.id_venta=v.id_venta AND d.estado<>'CONCILIADO'))
    AND (v_busqueda='' OR lower(v.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(coalesce(con.codigo,'')) LIKE '%'||v_busqueda||'%'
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
   'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),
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
-- Las dos operaciones se ejecutan dentro de una única transacción; si falla la conciliación se revierte la aprobación.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_cobro_venta_v2(p_actor bigint,p_venta bigint,p_cuenta bigint,p_fecha date,p_ref varchar,p_obs varchar)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE m record; doc bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos financieros.'; END IF;
 SELECT estado_revision INTO m FROM public.ven_ventas_medios_pago WHERE id_venta=p_venta FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'COBRO_NO_APTO|Cobro inexistente.'; END IF;
 IF m.estado_revision='PENDIENTE' THEN
  SELECT min(id_comprobante) INTO doc FROM public.ven_ventas_comprobantes WHERE id_venta=p_venta;
  IF doc IS NULL THEN RAISE EXCEPTION 'VOUCHER_REQUERIDO|No existe comprobante.'; END IF;
  PERFORM public.sp_fin_revisar_comprobante_venta_v1(p_actor,p_venta,doc,true,NULL::varchar);
 END IF;
 RETURN public.sp_fin_conciliar_cobro_venta_v1(p_actor,p_venta,p_cuenta,p_fecha,p_ref,p_obs);
END $fn$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_desglose_venta_v2(p_actor bigint,p_desglose bigint,p_cuenta bigint,p_fecha date,p_obs varchar)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE venta bigint; estado varchar;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos financieros.'; END IF;
 SELECT id_venta INTO venta FROM public.fin_ventas_desglose_comprobantes_v1 WHERE id_desglose=p_desglose;
 IF venta IS NULL THEN RAISE EXCEPTION 'DESGLOSE_NO_APTO|Comprobante inexistente.'; END IF;
 PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=venta FOR UPDATE;
 SELECT d.estado INTO estado FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_desglose=p_desglose FOR UPDATE;
 IF estado='PENDIENTE' THEN PERFORM public.sp_fin_revisar_desglose_venta_v1(p_actor,p_desglose,true,NULL::varchar); END IF;
 RETURN public.sp_fin_conciliar_desglose_venta_v1(p_actor,p_desglose,p_cuenta,p_fecha,p_obs);
END $fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_confirmar_cobro_venta_v2(bigint,bigint,bigint,date,varchar,varchar),
 sgi_finanzas_privado.sp_fin_confirmar_desglose_venta_v2(bigint,bigint,bigint,date,varchar) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_confirmar_cobro_venta_v2(bigint,bigint,bigint,date,varchar,varchar),
 sgi_finanzas_privado.sp_fin_confirmar_desglose_venta_v2(bigint,bigint,bigint,date,varchar) TO sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION public.sp_crm_cancelar_venta_pendiente_v6(p_actor bigint, p_venta bigint, p_motivo character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  x_lote bigint;
  x_reserva bigint;
  x_estado_lote integer;
  x_estado_nombre varchar;
  x_venta_codigo varchar;
  x_contrato bigint;
  x_contrato_codigo varchar;
  x_plan bigint;
  x_prospecto bigint;
  x_estado integer;
  x_lote_disponible integer;
  x_contrato_anulado integer;
  x_reserva_cancelada integer;
  x_plan_anulado integer;
  x_otra_venta boolean;
  x_otra_reserva boolean;
  x_tipo_seguimiento integer;
BEGIN
  IF p_actor IS NULL OR p_actor<=0 OR p_venta IS NULL OR p_venta<=0
     OR p_motivo IS NULL OR length(btrim(p_motivo)) NOT BETWEEN 10 AND 250 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Venta y motivo de 10-250 caracteres requeridos.';
  END IF;
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.reject'),false) THEN
    RAISE EXCEPTION 'DENEGADO|Se requiere sales.reject.';
  END IF;

  IF EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.ven_separaciones_grupo_lotes_v1 g USING(id_reserva) WHERE v.id_venta=p_venta) THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|La venta tiene una reserva acumulada. Solicite revisión financiera; no se libera el lote automáticamente.';
  END IF;
  SELECT id_lote INTO x_lote FROM public.ven_ventas WHERE id_venta=p_venta;
  IF x_lote IS NULL THEN
    RAISE EXCEPTION 'VENTA_NO_EXISTE|No existe la venta.';
  END IF;

  SELECT l.id_estado_lote,el.codigo INTO x_estado_lote,x_estado_nombre
  FROM public.inm_lotes l
  JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
  WHERE l.id_lote=x_lote FOR UPDATE OF l;

  IF x_estado_nombre IS DISTINCT FROM 'RESERVADO' THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|El lote ya no esta reservado.';
  END IF;

  SELECT v.codigo,v.id_reserva INTO x_venta_codigo,x_reserva
  FROM public.ven_ventas v
  JOIN public.cfg_estados_venta e ON e.id_estado_venta=v.id_estado_venta
  WHERE v.id_venta=p_venta AND e.codigo='PENDIENTE'
    AND v.codigo LIKE 'VTA-PND-%' FOR UPDATE OF v;
  IF x_venta_codigo IS NULL THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|Solo se anulan las nuevas ventas pendientes.';
  END IF;

  SELECT c.id_contrato,c.codigo INTO x_contrato,x_contrato_codigo
  FROM public.ven_contratos c
  JOIN public.cfg_estados_contrato e ON e.id_estado_contrato=c.id_estado_contrato
  WHERE c.id_venta=p_venta AND e.codigo='PENDIENTE_FIRMA' AND c.fecha_firma IS NULL
  FOR UPDATE OF c;
  IF x_contrato IS NULL OR
    (SELECT count(*) FROM public.ven_contratos WHERE id_venta=p_venta)<>1 THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|El contrato no esta pendiente de firma.';
  END IF;

  -- Mismo bloqueo que conciliación: no liberar un lote con dinero recibido.
  PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=p_venta FOR UPDATE;
  IF EXISTS (SELECT 1 FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago)
     WHERE (pg.id_venta=p_venta OR (x_reserva IS NOT NULL AND pg.id_reserva=x_reserva))
     AND ep.codigo='CONFIRMADO' AND pg.monto>0)
  THEN RAISE EXCEPTION 'VENTA_NO_CANCELABLE|Hay dinero confirmado; la anulación y liberación requieren resolución financiera.'; END IF;

  SELECT p.id_plan_pago INTO x_plan
  FROM public.pag_planes_pago p
  JOIN public.cfg_estados_plan_pago e ON e.id_estado_plan_pago=p.id_estado_plan_pago
  WHERE p.id_venta=p_venta AND e.codigo='PENDIENTE' AND p.es_vigente
  FOR UPDATE OF p;
  IF (SELECT count(*) FROM public.pag_planes_pago WHERE id_venta=p_venta)
     <> (CASE WHEN x_plan IS NULL THEN 0 ELSE 1 END)
     OR EXISTS (SELECT 1 FROM public.pag_cuotas WHERE id_plan_pago=x_plan) THEN
    RAISE EXCEPTION 'VENTA_NO_CANCELABLE|Existe actividad en el plan de pago.';
  END IF;

  SELECT id_estado_venta INTO STRICT x_estado FROM public.cfg_estados_venta
  WHERE codigo='ANULADA' AND activo;
  SELECT id_estado_contrato INTO STRICT x_contrato_anulado
  FROM public.cfg_estados_contrato WHERE codigo='ANULADO' AND activo;
  SELECT id_estado_lote INTO STRICT x_lote_disponible
  FROM public.cfg_estados_lote WHERE codigo='DISPONIBLE' AND activo;
  SELECT id_estado_reserva INTO STRICT x_reserva_cancelada
  FROM public.cfg_estados_reserva WHERE codigo='CANCELADA' AND activo;
  IF x_plan IS NOT NULL THEN
    SELECT id_estado_plan_pago INTO STRICT x_plan_anulado
    FROM public.cfg_estados_plan_pago WHERE codigo='ANULADO' AND activo;
  END IF;

  UPDATE public.ven_ventas SET id_estado_venta=x_estado,
    observaciones=concat_ws(' / ',nullif(observaciones,''),
      'CANCELADA por usuario '||p_actor||': '||btrim(p_motivo)),
    fecha_actualizacion=now()
  WHERE id_venta=p_venta;

  UPDATE public.ven_contratos
  SET id_estado_contrato=x_contrato_anulado,
    observaciones=concat_ws(' / ',nullif(observaciones,''),
      'ANULADO: '||btrim(p_motivo)),fecha_actualizacion=now()
  WHERE id_contrato=x_contrato;

  IF x_plan IS NOT NULL THEN
    UPDATE public.pag_planes_pago
    SET id_estado_plan_pago=x_plan_anulado,es_vigente=false,
      fecha_cierre=now(),motivo_cierre=left(btrim(p_motivo),255),
      fecha_actualizacion=now()
    WHERE id_plan_pago=x_plan;
  END IF;

  IF x_reserva IS NOT NULL THEN
    UPDATE public.ven_reservas r
    SET id_estado_reserva=x_reserva_cancelada,fecha_actualizacion=now()
    WHERE r.id_reserva=x_reserva AND r.id_lote=x_lote AND
      EXISTS (SELECT 1 FROM public.cfg_estados_reserva er
              WHERE er.id_estado_reserva=r.id_estado_reserva AND er.codigo='CONVERTIDA');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.ven_ventas v
    JOIN public.cfg_estados_venta e ON e.id_estado_venta=v.id_estado_venta
    WHERE v.id_lote=x_lote AND v.id_venta<>p_venta AND e.codigo<>'ANULADA'
  ) INTO x_otra_venta;

  SELECT EXISTS (
    SELECT 1 FROM public.ven_reservas r
    JOIN public.cfg_estados_reserva e ON e.id_estado_reserva=r.id_estado_reserva
    WHERE r.id_lote=x_lote AND e.codigo='VIGENTE' AND r.fecha_vencimiento>now()
  ) INTO x_otra_reserva;

  IF NOT x_otra_venta AND NOT x_otra_reserva THEN
    UPDATE public.inm_lotes
    SET id_estado_lote=x_lote_disponible,fecha_actualizacion=now()
    WHERE id_lote=x_lote;
    INSERT INTO public.inm_lotes_historial_estado
      (id_lote,id_estado_anterior,id_estado_nuevo,motivo,fecha_cambio,id_usuario)
    VALUES (x_lote,x_estado_lote,x_lote_disponible,
      left('Anulacion '||x_venta_codigo||': '||btrim(p_motivo),255),now(),p_actor);
  END IF;

  SELECT p.id_prospecto INTO x_prospecto
  FROM public.ven_ventas_clientes vc
  JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
  JOIN public.crm_prospectos p ON p.id_persona=cl.id_persona
  WHERE vc.id_venta=p_venta AND vc.titular
  ORDER BY p.id_prospecto DESC LIMIT 1;

  IF x_prospecto IS NOT NULL THEN
    SELECT id_tipo_seguimiento INTO x_tipo_seguimiento
    FROM public.cfg_tipos_seguimiento WHERE codigo='OTRO' AND activo;
    IF x_tipo_seguimiento IS NOT NULL THEN
      INSERT INTO public.crm_seguimientos
        (id_prospecto,id_tipo_seguimiento,asunto,detalle,resultado,
         requiere_seguimiento,id_usuario_registro)
      VALUES (x_prospecto,x_tipo_seguimiento,'Venta pendiente cancelada',
        'Venta '||x_venta_codigo||'; motivo: '||btrim(p_motivo),
        'Cancelada',false,p_actor);
    END IF;
  END IF;

  RETURN jsonb_build_object('success',true,'idVenta',p_venta,
    'codigoVenta',x_venta_codigo,'codigoContrato',x_contrato_codigo,
    'estadoVenta','ANULADA','estadoContrato','ANULADO',
    'estadoLote',CASE WHEN NOT x_otra_venta AND NOT x_otra_reserva
       THEN 'DISPONIBLE' ELSE 'RESERVADO' END,
    'motivo',btrim(p_motivo),'mensaje','Venta pendiente cancelada.');
EXCEPTION
  WHEN no_data_found OR too_many_rows THEN
    RAISE EXCEPTION 'CONFIGURACION_INVALIDA|Catalogos incompletos o duplicados.';
END;
$function$;
COMMIT;
