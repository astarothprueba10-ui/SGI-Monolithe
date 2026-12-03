-- 194: Cobro único de una o varias cuotas; evidencia múltiple y cuenta declarada.
-- Sin modificar ni borrar pagos anteriores. Requiere autorización y pruebas antes de aplicar.
BEGIN;
CREATE TABLE sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 (
 id_carga uuid PRIMARY KEY REFERENCES public.pag_cargas_voucher_cuota(id_carga),
 id_cuenta bigint NOT NULL REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera),
 solicitud jsonb NOT NULL
);
CREATE TABLE sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 (
 id_carga uuid NOT NULL REFERENCES sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2(id_carga),
 id_cuota bigint NOT NULL REFERENCES public.pag_cuotas(id_cuota),
 monto numeric(14,2) NOT NULL CHECK(monto>0),
 PRIMARY KEY(id_carga,id_cuota)
);
CREATE TABLE sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 (
 id_archivo uuid PRIMARY KEY,
 id_carga uuid NOT NULL REFERENCES sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2(id_carga),
 posicion integer NOT NULL CHECK(posicion BETWEEN 1 AND 8),
 nombre varchar(180) NOT NULL,
 mime varchar(100) NOT NULL,
 bytes bigint NOT NULL CHECK(bytes BETWEEN 1 AND 5242880),
 clave varchar NOT NULL UNIQUE,
 UNIQUE(id_carga,posicion)
);
ALTER TABLE sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2,sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2,sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 FROM PUBLIC, anon, authenticated, sigi_app_user, sgi_backend_user;

CREATE FUNCTION sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(p_cuenta bigint,p_moneda integer,p_metodo integer)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM public.fin_cuentas_financieras cf
 JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 JOIN public.cfg_metodos_pago m ON m.id_metodo_pago=p_metodo AND m.activo
 WHERE cf.id_cuenta_financiera=p_cuenta AND cf.activo AND cf.permite_ingresos
 AND cf.fecha_cierre IS NULL AND cf.codigo NOT ILIKE 'DEMO-%' AND cf.id_moneda=p_moneda
 AND ((m.codigo IN ('TRANSFERENCIA','DEPOSITO') AND t.codigo='BANCO')
 OR (m.codigo='EFECTIVO' AND t.codigo='CAJA') OR (m.codigo='YAPE_PLIN' AND t.codigo='BILLETERA_DIGITAL')));
$$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(p_carga uuid)
RETURNS boolean LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 WHERE id_carga=p_carga)
 AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a WHERE a.id_carga=p_carga AND NOT EXISTS(
 SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private' AND o.name=a.clave
 AND o.archived_at IS NULL AND o.is_delete_marker=false AND lower(coalesce(o.metadata->>'mimetype',''))=a.mime
 AND coalesce((o.metadata->>'size')::bigint,0)=a.bytes));
$$;
-- Un plan y una obligación por destino. Los saldos se recalculan bajo bloqueo.
CREATE FUNCTION sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(p_plan bigint,p_cuota bigint,p_carga uuid)
RETURNS numeric LANGUAGE sql STABLE SET search_path TO pg_catalog,public,pg_temp AS $$
 SELECT public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)
 FROM public.pag_cuotas c JOIN public.pag_planes_pago pp ON pp.id_plan_pago=c.id_plan_pago AND pp.es_vigente
 JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago AND ep.codigo='ACTIVO'
 JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota AND ec.codigo<>'ANULADA'
 WHERE c.id_cuota=p_cuota AND pp.id_plan_pago=p_plan
 AND EXISTS(SELECT 1 FROM public.ven_contratos ct JOIN public.cfg_estados_contrato ce USING(id_estado_contrato)
 WHERE ct.id_venta=pp.id_venta AND ce.codigo='VIGENTE' AND ct.fecha_firma IS NOT NULL)
 AND NOT EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_pagos p ON p.id_pago=cc.id_pago
 JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
 WHERE cc.id_carga IS DISTINCT FROM p_carga AND (e.codigo='REGISTRADO' OR (e.codigo='CONFIRMADO' AND p.monto>coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0)))
 AND (cc.id_cuota=p_cuota OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d
 WHERE d.id_carga=cc.id_carga AND d.id_cuota=p_cuota)));
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_preparar_cobro_cuotas_v2(p_actor bigint,p_req jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE k uuid; venta bigint; cuenta bigint; metodo integer; fecha date; referencia varchar; ids bigint[]; plan bigint; moneda integer; lote bigint; codmet varchar;
 q bigint; saldo numeric; total numeric:=0; f jsonb; pos integer:=0; aid uuid; nombre varchar; mime varchar; bytes bigint; clave varchar; ext varchar; oldreq jsonb; oldactor bigint; expira timestamptz;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.create'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos financieros.'; END IF;
 IF jsonb_typeof(p_req) IS DISTINCT FROM 'object' OR jsonb_typeof(p_req->'cuotas') IS DISTINCT FROM 'array' OR jsonb_typeof(p_req->'archivos') IS DISTINCT FROM 'array'
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Solicitud inválida.'; END IF;
 k:=(p_req->>'idSolicitud')::uuid; venta:=(p_req->>'idVenta')::bigint; cuenta:=(p_req->>'idCuentaFinanciera')::bigint;
 metodo:=(p_req->>'idMetodoPago')::integer; fecha:=(p_req->>'fechaOperacion')::date; referencia:=nullif(btrim(p_req->>'numeroOperacion'),'');
 SELECT array_agg(x::bigint ORDER BY x::bigint) INTO ids FROM jsonb_array_elements_text(p_req->'cuotas') x;
 IF k IS NULL OR venta IS NULL OR cuenta IS NULL OR metodo IS NULL OR fecha IS NULL OR fecha>(now() AT TIME ZONE 'America/Lima')::date
 OR fecha<(now() AT TIME ZONE 'America/Lima')::date-365 OR coalesce(cardinality(ids),0) NOT BETWEEN 1 AND 100
 OR (SELECT count(DISTINCT x) FROM unnest(ids) x)<>cardinality(ids) OR length(coalesce(referencia,''))>100
 OR jsonb_array_length(p_req->'archivos') NOT BETWEEN 1 AND 8 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Seleccione cuotas y documentos válidos.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('cobro-cuotas-v2:'||k::text,0));
 SELECT g.solicitud,c.id_actor,c.expira_en INTO oldreq,oldactor,expira
 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota c USING(id_carga) WHERE g.id_carga=k;
 IF FOUND THEN
  IF oldactor<>p_actor OR oldreq IS DISTINCT FROM p_req OR expira<now()
  OR EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota WHERE id_carga=k AND id_pago IS NOT NULL)
  THEN RAISE EXCEPTION 'CARGA_NO_DISPONIBLE|La solicitud no se puede reutilizar.'; END IF;
 ELSE
  SELECT pp.id_plan_pago,pp.id_moneda,v.id_lote INTO plan,moneda,lote
  FROM public.pag_planes_pago pp JOIN public.ven_ventas v USING(id_venta)
  JOIN public.cfg_estados_plan_pago ep USING(id_estado_plan_pago)
  WHERE pp.id_venta=venta AND pp.es_vigente AND ep.codigo='ACTIVO' FOR UPDATE OF pp;
  IF NOT FOUND THEN RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|No existe plan activo.'; END IF;
  PERFORM 1 FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=cuenta FOR UPDATE;
  IF NOT sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(cuenta,moneda,metodo) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta incompatible o inactiva.'; END IF;
  SELECT codigo INTO codmet FROM public.cfg_metodos_pago WHERE id_metodo_pago=metodo AND activo;
  IF (codmet='EFECTIVO' AND (referencia IS NOT NULL OR jsonb_array_length(p_req->'archivos')<>1))
  OR (codmet<>'EFECTIVO' AND length(coalesce(referencia,''))<4) THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|Verifique la referencia y el medio de pago.'; END IF;
  FOREACH q IN ARRAY ids LOOP
   PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=q AND id_plan_pago=plan FOR UPDATE;
   saldo:=sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(plan,q,k);
   IF saldo IS NULL OR saldo<=0 THEN RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|La cuota no está pendiente o ya tiene un cobro en revisión.'; END IF;
   total:=total+saldo;
  END LOOP;
  IF total IS DISTINCT FROM (p_req->>'montoEsperado')::numeric THEN RAISE EXCEPTION 'SALDO_CAMBIO|Actualice las cuotas y vuelva a seleccionar.'; END IF;
  FOR f IN SELECT value FROM jsonb_array_elements(p_req->'archivos') LOOP
   pos:=pos+1; nombre:=btrim(f->>'nombreArchivo'); mime:=f->>'tipoMime'; bytes:=(f->>'tamanioBytes')::bigint;
   IF nombre IS NULL OR length(nombre) NOT BETWEEN 1 AND 180 OR nombre ~ '[[:cntrl:]/]' OR strpos(nombre,chr(92))>0
   OR mime IS NULL OR mime NOT IN('application/pdf','image/jpeg','image/png','image/webp') OR bytes IS NULL OR bytes NOT BETWEEN 1 AND 5242880
   OR (codmet='EFECTIVO' AND (mime<>'application/pdf' OR nombre NOT LIKE 'DECLARACION-EFECTIVO-PENDIENTE-%'))
   THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Documento inválido.'; END IF;
   ext:=CASE mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' ELSE 'webp' END;
   IF NOT (lower(nombre) LIKE '%.'||ext OR (mime='image/jpeg' AND lower(nombre) LIKE '%.jpeg')) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Extensión incorrecta.'; END IF;
   aid:=CASE WHEN pos=1 THEN k ELSE gen_random_uuid() END;
   clave:='ventas/p-'||venta||'/l-'||lote||'/'||aid::text||'.'||ext;
   IF pos=1 THEN
    INSERT INTO public.pag_cargas_voucher_cuota(id_carga,id_actor,id_venta,id_plan_pago,id_cuota,monto,id_metodo_pago,fecha_operacion,numero_operacion,nombre_archivo,tipo_mime,tamanio_bytes,clave_archivo,expira_en)
    VALUES(k,p_actor,venta,plan,ids[1],total,metodo,fecha,referencia,nombre,mime,bytes,clave,now()+interval '30 minutes');
    INSERT INTO sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 VALUES(k,cuenta,p_req);
    INSERT INTO sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 SELECT k,x,sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(plan,x,k) FROM unnest(ids) x;
   END IF;
   INSERT INTO sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 VALUES(aid,k,pos,nombre,mime,bytes,clave);
  END LOOP;
 END IF;
 RETURN jsonb_build_object('idCarga',k,'archivos',(SELECT jsonb_agg(jsonb_build_object('idCarga',a.id_archivo,'bucket','vouchers-ventas-private','claveArchivo',a.clave,'tipoMime',a.mime) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a WHERE a.id_carga=k));
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_registrar_cobro_cuotas_v2(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE r public.pag_cargas_voucher_cuota%ROWTYPE; g record; d record; moneda integer; pago bigint; voucher bigint; ep integer; ev integer; saldo numeric;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.create'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Sin permiso de registro.'; END IF;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota WHERE id_carga=p_carga;
 IF NOT FOUND OR r.id_actor<>p_actor THEN RAISE EXCEPTION 'CARGA_NO_DISPONIBLE|Carga no autorizada.'; END IF;
 SELECT id_moneda INTO moneda FROM public.pag_planes_pago WHERE id_plan_pago=r.id_plan_pago FOR UPDATE;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota WHERE id_carga=p_carga FOR UPDATE;
 SELECT * INTO STRICT g FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 WHERE id_carga=p_carga;
 IF r.id_pago IS NOT NULL THEN RETURN jsonb_build_object('idPago',r.id_pago,'idVoucher',r.id_voucher,'idCuota',r.id_cuota,'estadoPago','REGISTRADO','estadoVoucher','PENDIENTE','reutilizado',true,'saldoAplicado',0); END IF;
 IF r.expira_en<now() OR NOT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(p_carga) THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Carga vencida o documentos incompletos.'; END IF;
 PERFORM 1 FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=g.id_cuenta FOR UPDATE;
 IF NOT sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(g.id_cuenta,moneda,r.id_metodo_pago) THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta incompatible o inactiva.'; END IF;
 FOR d IN SELECT * FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=p_carga ORDER BY id_cuota LOOP
  PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=d.id_cuota FOR UPDATE;
  saldo:=sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(r.id_plan_pago,d.id_cuota,p_carga);
  IF saldo IS DISTINCT FROM d.monto THEN RAISE EXCEPTION 'SALDO_CAMBIO|Existe otro pago o cambió el saldo de la cuota.'; END IF;
 END LOOP;
 IF r.monto IS DISTINCT FROM (SELECT sum(monto) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=p_carga) THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|Importe de cuotas incorrecto.'; END IF;
 IF r.numero_operacion IS NOT NULL THEN
  PERFORM pg_advisory_xact_lock(hashtextextended('CUOTA:'||r.id_venta||':'||r.id_metodo_pago||':'||lower(r.numero_operacion),0));
  IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago e USING(id_estado_pago)
   WHERE p.id_venta=r.id_venta AND p.id_metodo_pago=r.id_metodo_pago AND lower(btrim(p.numero_operacion))=lower(r.numero_operacion) AND e.codigo<>'ANULADO')
  THEN RAISE EXCEPTION 'PAGO_DUPLICADO|Número de operación ya registrado.'; END IF;
 END IF;
 SELECT id_estado_pago INTO STRICT ep FROM public.cfg_estados_pago WHERE codigo='REGISTRADO' AND activo;
 SELECT id_estado_voucher INTO STRICT ev FROM public.cfg_estados_voucher WHERE codigo='PENDIENTE' AND activo;
 INSERT INTO public.pag_pagos(id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro)
 VALUES(r.id_venta,r.id_plan_pago,ep,r.id_metodo_pago,moneda,'PAG-CUO-'||replace(p_carga::text,'-',''),r.monto,(r.fecha_operacion+time '12:00') AT TIME ZONE 'America/Lima',r.numero_operacion,'Cobro de cuotas pendiente de verificación',p_actor) RETURNING id_pago INTO pago;
 UPDATE public.pag_pagos SET codigo='PAG-CUO-'||to_char(fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(id_pago::text,greatest(6,length(id_pago::text)),'0') WHERE id_pago=pago;
 INSERT INTO public.pag_vouchers(id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,activo)
 VALUES(pago,ev,'VOU-CUO-'||replace(p_carga::text,'-',''),1,r.nombre_archivo,r.clave_archivo,r.tipo_mime,r.tamanio_bytes,now(),p_actor,true) RETURNING id_voucher INTO voucher;
 UPDATE public.pag_vouchers SET codigo='VOU-CUO-'||to_char(fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(id_voucher::text,greatest(6,length(id_voucher::text)),'0') WHERE id_voucher=voucher;
 UPDATE public.pag_cargas_voucher_cuota SET id_pago=pago,id_voucher=voucher WHERE id_carga=p_carga;
 RETURN jsonb_build_object('idPago',pago,'idVoucher',voucher,'idCuota',r.id_cuota,'estadoPago','REGISTRADO','estadoVoucher','PENDIENTE','reutilizado',false,'saldoAplicado',0);
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_ruta_archivo_cuotas_v2(p_actor bigint,p_voucher bigint,p_archivo uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE a record;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Sin acceso financiero.'; END IF;
 SELECT f.* INTO a FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 f JOIN public.pag_cargas_voucher_cuota c USING(id_carga)
 JOIN public.pag_vouchers v ON v.id_voucher=c.id_voucher AND v.activo WHERE c.id_voucher=p_voucher AND f.id_archivo=p_archivo;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private' AND o.name=a.clave AND o.archived_at IS NULL AND NOT o.is_delete_marker AND lower(coalesce(o.metadata->>'mimetype',''))=a.mime AND coalesce((o.metadata->>'size')::bigint,0)=a.bytes) THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|Documento privado no disponible.'; END IF;
 RETURN jsonb_build_object('bucket','vouchers-ventas-private','clave_archivo',a.clave,'nombre_archivo',a.nombre,'tipo_mime',a.mime);
END $$;

CREATE OR REPLACE FUNCTION public.sp_fin_aplicar_pago_confirmado_v1(p_actor bigint, p_solicitud uuid, p_id_pago bigint, p_tipo character varying, p_id_cuota bigint, p_monto numeric, p_observaciones character varying DEFAULT NULL::character varying)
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
   OR NOT r.es_vigente OR r.estado_plan<>'ACTIVO'
   OR NOT EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato e ON e.id_estado_contrato=ct.id_estado_contrato
      WHERE ct.id_venta=r.id_venta AND e.codigo='VIGENTE' AND ct.fecha_firma IS NOT NULL)
   OR NOT EXISTS(SELECT 1 FROM public.pag_vouchers vv
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vv.id_estado_voucher
         AND ev.codigo='APROBADO'
      WHERE vv.id_pago=r.id_pago AND vv.activo)
 THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Pago no confirmado o contrato no vigente.'; END IF;

 IF NOT public.fn_fin_voucher_privado_disponible_v1(p_id_pago) THEN
   RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|El pago confirmado carece de evidencia privada vigente.';
 END IF;

 IF p_tipo='CUOTA' THEN
   IF r.cuota_origen IS NULL OR (r.cuota_origen<>p_id_cuota AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d WHERE d.id_carga=r.id_carga AND d.id_cuota=p_id_cuota AND d.monto=p_monto))
      OR NOT EXISTS(SELECT 1 FROM public.pag_vouchers_cuota_revisiones rv
         WHERE rv.id_pago=r.id_pago AND rv.decision='APROBAR')
      OR EXISTS(SELECT 1 FROM public.pag_cuotas q
        JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=q.id_estado_cuota
        WHERE q.id_cuota=p_id_cuota AND ec.codigo='ANULADA')
   THEN RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|El comprobante no está aprobado para esa cuota.'; END IF;
   IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 WHERE id_carga=r.id_carga)
   AND NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d WHERE d.id_carga=r.id_carga AND d.id_cuota=p_id_cuota AND d.monto=p_monto)
   THEN RAISE EXCEPTION 'DESTINO_INVALIDO|El cobro agrupado solo admite sus destinos exactos.'; END IF;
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

CREATE FUNCTION sgi_finanzas_privado.sp_fin_decidir_cobro_cuotas_v2(p_actor bigint,p_voucher bigint,p_aprobar boolean,p_motivo varchar,p_obs varchar,p_cuenta bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE r public.pag_cargas_voucher_cuota%ROWTYPE; g record; p record; v record; d record; rev record; moneda integer; ep integer; ev integer; cat bigint; em integer; mov bigint; revision bigint; a jsonb; saldo numeric; motivo varchar:=nullif(btrim(p_motivo),''); obs varchar:=nullif(btrim(p_obs),''); accion varchar;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos de revisión.'; END IF;
 IF p_aprobar IS NULL OR length(coalesce(obs,''))>500 OR length(coalesce(motivo,''))>255 OR (p_aprobar AND (motivo IS NOT NULL OR p_cuenta IS NULL)) OR (NOT p_aprobar AND length(coalesce(motivo,''))<5)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Decisión inválida.'; END IF;
 accion:=CASE WHEN p_aprobar THEN 'APROBAR' ELSE 'RECHAZAR' END;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota WHERE id_voucher=p_voucher;
 IF NOT FOUND THEN RAISE EXCEPTION 'VOUCHER_NO_DISPONIBLE|Comprobante no disponible.'; END IF;
 SELECT id_moneda INTO moneda FROM public.pag_planes_pago WHERE id_plan_pago=r.id_plan_pago FOR UPDATE;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota WHERE id_voucher=p_voucher FOR UPDATE;
 SELECT * INTO STRICT g FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 WHERE id_carga=r.id_carga;
 SELECT pg.*,e.codigo estado INTO STRICT p FROM public.pag_pagos pg JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE pg.id_pago=r.id_pago FOR UPDATE OF pg;
 SELECT vv.*,e.codigo estado INTO STRICT v FROM public.pag_vouchers vv JOIN public.cfg_estados_voucher e USING(id_estado_voucher) WHERE vv.id_voucher=p_voucher AND vv.id_pago=p.id_pago FOR UPDATE OF vv;
 IF NOT v.activo OR p_actor IN(r.id_actor,p.id_usuario_registro,v.id_usuario_carga) THEN RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|El revisor debe ser distinto del registrador.'; END IF;
 IF p_aprobar AND p_cuenta IS DISTINCT FROM g.id_cuenta THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta debe coincidir con la declarada.'; END IF;
 SELECT * INTO rev FROM public.pag_vouchers_cuota_revisiones WHERE id_voucher=p_voucher;
 IF FOUND THEN
  IF rev.id_revisor=p_actor AND rev.decision=accion AND rev.motivo_rechazo IS NOT DISTINCT FROM motivo AND rev.observaciones IS NOT DISTINCT FROM obs
   AND ((p_aprobar AND p.estado='CONFIRMADO' AND v.estado='APROBADO') OR (NOT p_aprobar AND p.estado='ANULADO' AND v.estado='RECHAZADO'))
  THEN
   IF p_aprobar THEN
    SELECT id_movimiento INTO mov FROM public.fin_movimientos fm WHERE fm.id_pago=p.id_pago AND fm.id_cuenta_financiera=g.id_cuenta AND fm.monto=p.monto AND EXISTS(SELECT 1 FROM public.cfg_estados_movimiento_financiero e WHERE e.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero AND e.codigo='CONFIRMADO');
    IF mov IS NULL OR (SELECT coalesce(sum(monto_aplicado),0) FROM public.pag_aplicaciones_pago WHERE id_pago=p.id_pago AND activo)<>p.monto THEN RAISE EXCEPTION 'CONCILIACION_CONFLICTO|Pago previamente revertido o inconsistente.'; END IF;
   END IF;
   RETURN jsonb_build_object('idRevision',rev.id_revision,'idPago',p.id_pago,'idVoucher',p_voucher,'idCuota',r.id_cuota,'estadoPago',p.estado,'estadoVoucher',v.estado,'reutilizado',true,'resolucionAutomatica',p_aprobar,'saldoAplicado',CASE WHEN p_aprobar THEN p.monto ELSE 0 END,'idMovimiento',mov);
  END IF;
  RAISE EXCEPTION 'REVISION_CERRADA|El comprobante ya tiene una decisión.';
 END IF;
 IF p.estado<>'REGISTRADO' OR v.estado<>'PENDIENTE' OR p.monto<>r.monto OR p.id_venta<>r.id_venta OR p.id_plan_pago<>r.id_plan_pago
 OR EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago WHERE id_pago=p.id_pago AND activo) OR EXISTS(SELECT 1 FROM public.fin_movimientos WHERE id_pago=p.id_pago)
 THEN RAISE EXCEPTION 'REVISION_CERRADA|El pago no está disponible.'; END IF;
 IF p_aprobar THEN
  PERFORM 1 FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta FOR UPDATE;
  IF NOT sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(p_cuenta,moneda,r.id_metodo_pago) OR NOT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(r.id_carga)
  THEN RAISE EXCEPTION 'COBRO_NO_APTO|Cuenta o evidencias no disponibles.'; END IF;
  FOR d IN SELECT * FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=r.id_carga ORDER BY id_cuota LOOP
   PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=d.id_cuota FOR UPDATE;
   saldo:=sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(r.id_plan_pago,d.id_cuota,r.id_carga);
   IF saldo IS DISTINCT FROM d.monto THEN RAISE EXCEPTION 'SALDO_CAMBIO|Otra operación cambió el saldo. Rechace o revise el cobro.'; END IF;
  END LOOP;
  IF p.monto IS DISTINCT FROM (SELECT sum(monto) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=r.id_carga) THEN RAISE EXCEPTION 'MONTO_INCONSISTENTE|Importe de cuotas incorrecto.'; END IF;
  IF r.numero_operacion IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended('FIN_VENTA:'||moneda::text||':'||lower(r.numero_operacion),0));
   IF EXISTS(SELECT 1 FROM public.pag_pagos px JOIN public.cfg_estados_pago e USING(id_estado_pago) WHERE px.id_pago<>p.id_pago AND px.id_moneda=moneda AND lower(btrim(px.numero_operacion))=lower(r.numero_operacion) AND e.codigo='CONFIRMADO') THEN RAISE EXCEPTION 'PAGO_DUPLICADO|Referencia ya confirmada.'; END IF;
  END IF;
 END IF;
 SELECT id_estado_pago INTO STRICT ep FROM public.cfg_estados_pago WHERE codigo=CASE WHEN p_aprobar THEN 'CONFIRMADO' ELSE 'ANULADO' END AND activo;
 SELECT id_estado_voucher INTO STRICT ev FROM public.cfg_estados_voucher WHERE codigo=CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'RECHAZADO' END AND activo;
 UPDATE public.pag_vouchers SET id_estado_voucher=ev,fecha_validacion=now(),id_usuario_validacion=p_actor,motivo_rechazo=motivo,observaciones_validacion=obs,fecha_actualizacion=now() WHERE id_voucher=p_voucher;
 IF p_aprobar THEN UPDATE public.pag_pagos SET id_estado_pago=ep,fecha_confirmacion=now(),id_usuario_confirmacion=p_actor,fecha_actualizacion=now() WHERE id_pago=p.id_pago;
 ELSE UPDATE public.pag_pagos SET id_estado_pago=ep,fecha_anulacion=now(),id_usuario_anulacion=p_actor,motivo_anulacion=motivo,fecha_actualizacion=now() WHERE id_pago=p.id_pago; END IF;
 INSERT INTO public.pag_vouchers_cuota_revisiones(id_voucher,id_pago,id_cuota,id_revisor,decision,motivo_rechazo,observaciones,monto_pago,saldo_en_revision)
 VALUES(p_voucher,p.id_pago,r.id_cuota,p_actor,accion,motivo,obs,p.monto,p.monto) RETURNING id_revision INTO revision;
 IF p_aprobar THEN
  FOR d IN SELECT * FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 WHERE id_carga=r.id_carga ORDER BY id_cuota LOOP
   a:=public.sp_fin_aplicar_pago_confirmado_v1(p_actor,md5('fin-cuotas-v2:'||p.id_pago::text||':'||d.id_cuota::text)::uuid,p.id_pago,'CUOTA',d.id_cuota,d.monto,'Aplicación automática de cuota');
   IF (a->>'activo')::boolean IS DISTINCT FROM true OR (a->>'montoAplicado')::numeric IS DISTINCT FROM d.monto THEN RAISE EXCEPTION 'APLICACION_INCOMPLETA|No se aplicaron todas las cuotas.'; END IF;
  END LOOP;
  SELECT ca.id_categoria INTO STRICT cat FROM public.fin_categorias ca JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero) WHERE ca.codigo='INGRESO_CUOTA_VENTA' AND ca.activo AND t.codigo='INGRESO';
  SELECT id_estado_movimiento_financiero INTO STRICT em FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
  INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
  VALUES(cat,p_cuenta,em,p.id_pago,'FIN-PAG-'||p.id_pago,p.monto,p.fecha_operacion,p.numero_operacion,'Ingreso de cuotas - '||p.codigo,'Confirmación y aplicación automática de cuotas',p_actor,p_actor,now()) RETURNING id_movimiento INTO mov;
 END IF;
 RETURN jsonb_build_object('idRevision',revision,'idPago',p.id_pago,'idVoucher',p_voucher,'idCuota',r.id_cuota,'estadoPago',CASE WHEN p_aprobar THEN 'CONFIRMADO' ELSE 'ANULADO' END,'estadoVoucher',CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'RECHAZADO' END,'reutilizado',false,'resolucionAutomatica',p_aprobar,'saldoAplicado',CASE WHEN p_aprobar THEN p.monto ELSE 0 END,'idMovimiento',mov);
END $$;

CREATE OR REPLACE FUNCTION public.sp_fin_registrar_voucher_cuota_pendiente_v1(p_actor bigint, p_id_carga uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 r public.pag_cargas_voucher_cuota%ROWTYPE;
 v_estado_pago integer;v_estado_voucher integer;
 v_pago bigint;v_voucher bigint;v_moneda integer;v_saldo numeric;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
   p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Sin permiso para registrar comprobantes.'; END IF;
 IF p_id_carga IS NULL THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Carga inválida.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 WHERE id_carga=p_id_carga) THEN RETURN sgi_finanzas_privado.sp_fin_registrar_cobro_cuotas_v2(p_actor,p_id_carga); END IF;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota WHERE id_carga=p_id_carga;
 IF FOUND THEN PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=r.id_plan_pago FOR UPDATE; END IF;
 SELECT * INTO r FROM public.pag_cargas_voucher_cuota
   WHERE id_carga=p_id_carga FOR UPDATE;
 IF NOT FOUND OR r.id_actor<>p_actor THEN
    RAISE EXCEPTION 'CARGA_NO_DISPONIBLE|Carga inexistente o no autorizada.'; END IF;
 IF r.id_pago IS NOT NULL THEN
    RETURN jsonb_build_object(
      'idPago',r.id_pago,'idVoucher',r.id_voucher,
      'idCuota',r.id_cuota,'estadoPago','REGISTRADO',
      'estadoVoucher','PENDIENTE','reutilizado',true,
      'saldoAplicado',0);
 END IF;
 IF r.expira_en<now() THEN
    RAISE EXCEPTION 'CARGA_EXPIRADA|Solicite otra URL para el comprobante.'; END IF;
 IF NOT EXISTS(
    SELECT 1 FROM storage.objects o WHERE
      o.bucket_id='vouchers-ventas-private'
      AND o.name=r.clave_archivo
      AND o.archived_at IS NULL AND o.is_delete_marker=false
      AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
      AND (o.metadata->>'size')::bigint=r.tamanio_bytes
      AND r.tamanio_bytes BETWEEN 1 AND 5242880)
 THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|El archivo cargado no coincide con lo autorizado.'; END IF;

 SELECT pp.id_moneda INTO v_moneda
 FROM public.pag_cuotas c
 JOIN public.pag_planes_pago pp ON pp.id_plan_pago=c.id_plan_pago
 JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
   AND ep.codigo='ACTIVO'
 JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
 WHERE c.id_cuota=r.id_cuota AND pp.id_plan_pago=r.id_plan_pago
   AND pp.id_venta=r.id_venta AND pp.es_vigente AND ec.codigo<>'ANULADA'
   AND EXISTS(SELECT 1 FROM public.ven_contratos ct
     JOIN public.cfg_estados_contrato ce ON ce.id_estado_contrato=ct.id_estado_contrato
     WHERE ct.id_venta=r.id_venta AND ce.codigo='VIGENTE'
       AND ct.fecha_firma IS NOT NULL);
 IF v_moneda IS NULL THEN
   RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|La venta cambió de estado antes del registro.'; END IF;
 IF sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(r.id_plan_pago,r.id_cuota,r.id_carga) IS NULL THEN
   RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|La cuota tiene un comprobante pendiente de revisión.'; END IF;
 v_saldo:=public.fn_fin_saldo_cuota_confirmado_v1(r.id_cuota);
 IF v_saldo IS NULL OR r.monto>v_saldo THEN
   RAISE EXCEPTION 'IMPORTE_INVALIDO|La cuota ya no admite este importe.'; END IF;
 -- Serializa números de operación para no registrar dos cargas simultáneas.
 IF r.numero_operacion IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(
     'CUOTA:'||r.id_venta||':'||r.id_metodo_pago||':'||lower(r.numero_operacion),0));
 END IF;
 IF r.numero_operacion IS NOT NULL
   AND EXISTS(
      SELECT 1 FROM public.pag_pagos p
      JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
      WHERE p.id_venta=r.id_venta AND p.id_metodo_pago=r.id_metodo_pago
        AND lower(btrim(p.numero_operacion))=lower(r.numero_operacion)
        AND e.codigo<>'ANULADO'
   )
 THEN RAISE EXCEPTION 'PAGO_DUPLICADO|El número de operación ya fue registrado.'; END IF;
 SELECT id_estado_pago INTO STRICT v_estado_pago
 FROM public.cfg_estados_pago WHERE codigo='REGISTRADO' AND activo=true;
 SELECT id_estado_voucher INTO STRICT v_estado_voucher
 FROM public.cfg_estados_voucher WHERE codigo='PENDIENTE' AND activo=true;

 INSERT INTO public.pag_pagos(
  id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,
  id_moneda,codigo,monto,fecha_operacion,numero_operacion,
  observaciones,id_usuario_registro
 ) VALUES(
  NULL,r.id_venta,r.id_plan_pago,v_estado_pago,r.id_metodo_pago,
  v_moneda,'PAG-CUO-'||replace(r.id_carga::text,'-',''),
  r.monto,(r.fecha_operacion+time '12:00') AT TIME ZONE 'America/Lima',
  r.numero_operacion,'Voucher pendiente para cuota '||r.id_cuota,r.id_actor
 ) RETURNING id_pago INTO v_pago;
 UPDATE public.pag_pagos SET codigo='PAG-CUO-'||to_char(fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v_pago::text,6,'0') WHERE id_pago=v_pago;

 INSERT INTO public.pag_vouchers(
  id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
  clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,activo
 ) VALUES(
  v_pago,v_estado_voucher,'VOU-CUO-'||replace(r.id_carga::text,'-',''),
  1,r.nombre_archivo,r.clave_archivo,r.tipo_mime,r.tamanio_bytes,
  now(),r.id_actor,true
 ) RETURNING id_voucher INTO v_voucher;
 UPDATE public.pag_vouchers SET codigo='VOU-CUO-'||to_char(fecha_carga AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v_voucher::text,6,'0') WHERE id_voucher=v_voucher;

 UPDATE public.pag_cargas_voucher_cuota
   SET id_pago=v_pago,id_voucher=v_voucher WHERE id_carga=p_id_carga;
 RETURN jsonb_build_object(
   'idPago',v_pago,'idVoucher',v_voucher,
   'idCuota',r.id_cuota,'estadoPago','REGISTRADO',
   'estadoVoucher','PENDIENTE','reutilizado',false,
   'saldoAplicado',0);
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_finanzas_revisar_voucher_cuota_v1(p_actor bigint, p_id_voucher bigint, p_aprobar boolean, p_motivo character varying DEFAULT NULL::character varying, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 r record;
 v_cuota bigint;
 v_estado_voucher varchar;
 v_estado_pago varchar;
 v_estado_voucher_nuevo integer;
 v_estado_pago_nuevo integer;
 v_revision bigint;
 v_prev public.pag_vouchers_cuota_revisiones%ROWTYPE;
 v_motivo varchar:=nullif(btrim(p_motivo),'');
 v_obs varchar:=nullif(btrim(p_observaciones),'');
 v_saldo numeric;
 v_sin_aplicar numeric;
 v_disponible numeric;
 v_decision varchar:=CASE WHEN p_aprobar IS TRUE THEN 'APROBAR' ELSE 'RECHAZAR' END;
BEGIN
 -- Comprobación doble: Jwt @PreAuthorize en Core y permiso real en SQL.
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,'finance.view'::varchar),false)
    OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|La revisión requiere finance.view y finance.edit.'; END IF;
 IF p_id_voucher IS NULL OR p_id_voucher<=0 OR p_aprobar IS NULL
    OR length(coalesce(p_observaciones,''))>500
    OR length(coalesce(p_motivo,''))>255
    OR (p_aprobar AND v_motivo IS NOT NULL)
    OR (NOT p_aprobar AND (v_motivo IS NULL
      OR length(v_motivo)<5))
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Decisión o motivo de revisión inválidos.'; END IF;

 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota c USING(id_carga) WHERE c.id_voucher=p_id_voucher) THEN RAISE EXCEPTION 'DESTINO_INVALIDO|Utilice la revisión financiera de cobros agrupados.'; END IF;
 -- Una revisión de CUOTAS solo existe para un voucher finalizado por 5.3.2.
 -- En particular, no se permite aprobar vouchers de separaciones.
 SELECT c.id_cuota INTO v_cuota
 FROM public.pag_cargas_voucher_cuota c
 WHERE c.id_voucher=p_id_voucher
   AND c.id_pago IS NOT NULL;
 IF v_cuota IS NULL THEN
   RAISE EXCEPTION 'VOUCHER_NO_DISPONIBLE|Comprobante no elegible para revisión de cuotas.'; END IF;

 -- Orden de bloqueo: CUOTA, CARGA, PAGO, VOUCHER.
 -- Todos los revisores de una misma cuota serializan disponibilidad.
 PERFORM 1 FROM public.pag_cuotas
 WHERE id_cuota=v_cuota FOR UPDATE;
 SELECT c.id_carga,c.id_actor,c.id_cuota,c.id_venta,c.id_plan_pago,
   c.id_pago,c.id_voucher,c.monto,c.clave_archivo,c.tipo_mime,c.tamanio_bytes,
   p.id_estado_pago,p.id_usuario_registro,p.id_reserva,p.id_metodo_pago,
   p.id_venta AS pago_venta,p.id_plan_pago AS pago_plan,
   p.monto AS pago_monto,
   v.id_estado_voucher,v.id_usuario_carga,v.clave_archivo AS voucher_clave,
   v.tipo_mime AS voucher_mime,v.tamanio_bytes AS voucher_bytes,
   v.activo
 INTO r
 FROM public.pag_cargas_voucher_cuota c
 JOIN public.pag_pagos p ON p.id_pago=c.id_pago
 JOIN public.pag_vouchers v ON v.id_voucher=c.id_voucher AND v.id_pago=p.id_pago
 WHERE c.id_voucher=p_id_voucher
 FOR UPDATE OF c,p,v;
 IF NOT FOUND OR r.id_cuota<>v_cuota OR r.id_reserva IS NOT NULL
   OR r.pago_venta<>r.id_venta OR r.pago_plan<>r.id_plan_pago
   OR r.pago_monto<>r.monto OR NOT r.activo
 THEN RAISE EXCEPTION 'VOUCHER_NO_DISPONIBLE|La relación de pago y cuota es inconsistente.'; END IF;
 IF p_actor=r.id_actor OR p_actor=r.id_usuario_registro OR p_actor=r.id_usuario_carga
 THEN RAISE EXCEPTION 'AUTOAPROBACION_DENEGADA|El registrador no puede revisar su propio comprobante.'; END IF;

 SELECT codigo INTO STRICT v_estado_voucher
 FROM public.cfg_estados_voucher WHERE id_estado_voucher=r.id_estado_voucher;
 SELECT codigo INTO STRICT v_estado_pago
 FROM public.cfg_estados_pago WHERE id_estado_pago=r.id_estado_pago;

 -- La decisión de un voucher es inmutable. El MISMO revisor puede
 -- repetir exactamente la misma petición, sin escribir de nuevo.
 SELECT * INTO v_prev
 FROM public.pag_vouchers_cuota_revisiones WHERE id_voucher=p_id_voucher;
 IF FOUND THEN
   IF v_prev.decision=v_decision AND v_prev.id_revisor=p_actor
      AND v_prev.motivo_rechazo IS NOT DISTINCT FROM v_motivo
      AND v_prev.observaciones IS NOT DISTINCT FROM v_obs
      AND ((v_decision='APROBAR' AND v_estado_voucher='APROBADO'
             AND v_estado_pago='CONFIRMADO')
        OR (v_decision='RECHAZAR' AND v_estado_voucher='RECHAZADO'
             AND v_estado_pago='ANULADO'))
   THEN RETURN jsonb_build_object(
     'idRevision',v_prev.id_revision,'idVoucher',r.id_voucher,
     'idPago',r.id_pago,'idCuota',r.id_cuota,
     'estadoVoucher',v_estado_voucher,'estadoPago',v_estado_pago,
     'reutilizado',true,'saldoAplicado',0,
     'accion',v_prev.decision,'resolucionAutomatica',false);
   END IF;
   RAISE EXCEPTION 'REVISION_CERRADA|El voucher ya tiene una decisión registrada.'; END IF;
 IF v_estado_voucher<>'PENDIENTE' OR v_estado_pago<>'REGISTRADO'
 THEN RAISE EXCEPTION 'REVISION_CERRADA|El voucher o pago ya no está pendiente.'; END IF;

 -- Un asiento contable previo contradice el estado inicial y requiere
 -- conciliación manual; este procedimiento no corrige históricos.
 IF EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago a
           WHERE a.id_pago=r.id_pago AND a.activo)
 THEN RAISE EXCEPTION 'REVISION_CERRADA|El pago ya tiene aplicaciones contables.'; END IF;

 SELECT public.fn_fin_saldo_cuota_confirmado_v1(r.id_cuota)
 INTO v_saldo;
 IF v_saldo IS NULL THEN
   RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|Cuota no encontrada.'; END IF;

 IF p_aprobar THEN
   -- El pago solo se confirma si aún corresponde a una cuota activa
   -- y contrato firmado en vigor. Un contrato cerrado exige revisión aparte.
   IF NOT EXISTS(
     SELECT 1 FROM public.pag_cuotas q
     JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=q.id_estado_cuota
     JOIN public.pag_planes_pago pp ON pp.id_plan_pago=q.id_plan_pago
        AND pp.id_venta=r.id_venta AND pp.es_vigente=true
     JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
     WHERE q.id_cuota=r.id_cuota AND pp.id_plan_pago=r.id_plan_pago
        AND ep.codigo='ACTIVO' AND ec.codigo<>'ANULADA'
        AND EXISTS (SELECT 1 FROM public.ven_contratos ct
          JOIN public.cfg_estados_contrato est
            ON est.id_estado_contrato=ct.id_estado_contrato
          WHERE ct.id_venta=r.id_venta AND est.codigo='VIGENTE'
            AND ct.fecha_firma IS NOT NULL)
   ) THEN RAISE EXCEPTION 'CUOTA_NO_DISPONIBLE|Contrato o plan ya no está activo.'; END IF;

   -- Verificar el OBJETO REAL (no solo la ruta guardada).
   IF r.clave_archivo<>r.voucher_clave OR r.tipo_mime IS DISTINCT FROM r.voucher_mime
      OR r.tamanio_bytes IS DISTINCT FROM r.voucher_bytes
      OR r.clave_archivo !~
        '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
      OR NOT EXISTS(SELECT 1 FROM storage.objects o
         WHERE o.bucket_id='vouchers-ventas-private'
           AND o.name=r.clave_archivo
           AND o.archived_at IS NULL AND o.is_delete_marker=false
           AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
           AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes
           AND r.tamanio_bytes BETWEEN 1 AND 5242880)
   THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|No se encontró el comprobante privado verificado.'; END IF;

   -- Evitar sobre-confirmar una misma cuota con dos vouchers pendientes.
   -- Solo se reserva el importe de pagos CONFIRMADOS todavía NO aplicados.
   SELECT coalesce(sum(greatest(0,p.monto-coalesce(a.aplicado,0))),0)
   INTO v_sin_aplicar
   FROM public.pag_cargas_voucher_cuota c
   JOIN public.pag_pagos p ON p.id_pago=c.id_pago
   JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
     AND ep.codigo='CONFIRMADO'
   LEFT JOIN LATERAL (
     SELECT sum(ap.monto_aplicado) AS aplicado
     FROM public.pag_aplicaciones_pago ap WHERE ap.id_pago=p.id_pago AND ap.activo
   ) a ON true
   WHERE c.id_cuota=r.id_cuota AND c.id_pago<>r.id_pago;
   v_disponible:=greatest(0,v_saldo-v_sin_aplicar);
   IF r.monto>v_disponible THEN
      RAISE EXCEPTION 'MONTO_NO_DISPONIBLE|Existen pagos confirmados pendientes de aplicación para esta cuota.'; END IF;

   SELECT id_estado_voucher INTO STRICT v_estado_voucher_nuevo
   FROM public.cfg_estados_voucher WHERE codigo='APROBADO' AND activo=true;
   SELECT id_estado_pago INTO STRICT v_estado_pago_nuevo
   FROM public.cfg_estados_pago WHERE codigo='CONFIRMADO' AND activo=true;
   UPDATE public.pag_vouchers
     SET id_estado_voucher=v_estado_voucher_nuevo,
         fecha_validacion=now(),id_usuario_validacion=p_actor,
         motivo_rechazo=NULL,observaciones_validacion=v_obs,
         fecha_actualizacion=now()
   WHERE id_voucher=p_id_voucher;
   UPDATE public.pag_pagos
     SET id_estado_pago=v_estado_pago_nuevo,
         fecha_confirmacion=now(),id_usuario_confirmacion=p_actor,
         fecha_actualizacion=now()
   WHERE id_pago=r.id_pago;
 ELSE
   SELECT id_estado_voucher INTO STRICT v_estado_voucher_nuevo
   FROM public.cfg_estados_voucher WHERE codigo='RECHAZADO' AND activo=true;
   SELECT id_estado_pago INTO STRICT v_estado_pago_nuevo
   FROM public.cfg_estados_pago WHERE codigo='ANULADO' AND activo=true;
   UPDATE public.pag_vouchers
     SET id_estado_voucher=v_estado_voucher_nuevo,
         fecha_validacion=now(),id_usuario_validacion=p_actor,
         motivo_rechazo=v_motivo,observaciones_validacion=v_obs,
         fecha_actualizacion=now()
   WHERE id_voucher=p_id_voucher;
   UPDATE public.pag_pagos
     SET id_estado_pago=v_estado_pago_nuevo,
         fecha_anulacion=now(),id_usuario_anulacion=p_actor,
         motivo_anulacion=v_motivo,fecha_actualizacion=now()
   WHERE id_pago=r.id_pago;
 END IF;

 INSERT INTO public.pag_vouchers_cuota_revisiones(
    id_voucher,id_pago,id_cuota,id_revisor,decision,
    motivo_rechazo,observaciones,monto_pago,saldo_en_revision)
 VALUES(r.id_voucher,r.id_pago,r.id_cuota,p_actor,
    v_decision,v_motivo,v_obs,r.monto,v_saldo)
 RETURNING id_revision INTO v_revision;

 RETURN jsonb_build_object(
   'idRevision',v_revision,'idVoucher',r.id_voucher,
   'idPago',r.id_pago,'idCuota',r.id_cuota,
   'estadoVoucher',CASE WHEN p_aprobar THEN 'APROBADO' ELSE 'RECHAZADO' END,
   'estadoPago',CASE WHEN p_aprobar THEN 'CONFIRMADO' ELSE 'ANULADO' END,
   'accion',v_decision,'reutilizado',false,
   'saldoAplicado',0,'resolucionAutomatica',false);
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_finanzas_revisar_voucher_financiamiento_v2(p_actor bigint, p_voucher bigint, p_aprobar boolean, p_motivo character varying DEFAULT NULL::character varying, p_observaciones character varying DEFAULT NULL::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota c USING(id_carga) WHERE c.id_voucher=p_voucher) THEN
  IF p_aprobar IS DISTINCT FROM false THEN RAISE EXCEPTION 'CUENTA_OBLIGATORIA|Confirme con la cuenta declarada.'; END IF;
  RETURN sgi_finanzas_privado.sp_fin_decidir_cobro_cuotas_v2(p_actor,p_voucher,false,p_motivo,p_observaciones,NULL);
 END IF;
 IF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1
    WHERE id_voucher=p_voucher)
 THEN RETURN public.sp_finanzas_revisar_voucher_inicial_v1(
   p_actor,p_voucher,p_aprobar,p_motivo,p_observaciones); END IF;
 RETURN public.sp_finanzas_revisar_voucher_cuota_v1(
   p_actor,p_voucher,p_aprobar,p_motivo,p_observaciones);
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(p_actor bigint, p_voucher bigint, p_cuenta bigint, p_observaciones character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE r record; c record; a jsonb; decision jsonb; v_categoria bigint; v_estado int;
 v_mov bigint; v_monto_aplicado numeric; v_tipo varchar; v_cuota bigint; v_plan bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view y finance.edit.'; END IF;
 IF p_voucher IS NULL OR p_voucher<=0 OR p_cuenta IS NULL OR p_cuenta<=0
 OR length(coalesce(p_observaciones,''))>500 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta y comprobante obligatorios.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota c USING(id_carga) WHERE c.id_voucher=p_voucher) THEN RETURN sgi_finanzas_privado.sp_fin_decidir_cobro_cuotas_v2(p_actor,p_voucher,true,NULL,p_observaciones,p_cuenta); END IF;
 SELECT p.id_plan_pago INTO v_plan FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago)
 WHERE v.id_voucher=p_voucher AND v.activo AND p.id_reserva IS NULL;
 IF v_plan IS NULL THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Pago sin plan.'; END IF;
 -- Mismo orden de bloqueos que los procedimientos de revisión e imputación.
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=v_plan FOR UPDATE;
 SELECT cc.id_cuota INTO v_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=p_voucher;
 IF v_cuota IS NOT NULL THEN v_tipo:='CUOTA';
 ELSIF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=p_voucher)
 THEN v_tipo:='INICIAL';
 ELSE RAISE EXCEPTION 'DESTINO_INVALIDO|Comprobante sin destino autorizado.'; END IF;
 IF v_cuota IS NOT NULL THEN PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=v_cuota AND id_plan_pago=v_plan FOR UPDATE; END IF;
 -- Los procedimientos existentes verifican archivo, segregación, saldo, contrato y auditoría.
 decision:=public.sp_finanzas_revisar_voucher_financiamiento_v2(p_actor,p_voucher,true,NULL::varchar,p_observaciones);
 SELECT p.*,mp.codigo metodo INTO STRICT r FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE p.id_pago=(decision->>'idPago')::bigint AND p.id_plan_pago=v_plan FOR UPDATE OF p;
 SELECT cf.id_moneda,cf.activo,cf.permite_ingresos,cf.fecha_cierre,cf.codigo,t.codigo tipo INTO c
 FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
 IF NOT FOUND OR c.activo IS DISTINCT FROM true OR c.permite_ingresos IS DISTINCT FROM true
 OR c.fecha_cierre IS NOT NULL OR c.codigo ILIKE 'DEMO-%' OR c.id_moneda IS DISTINCT FROM r.id_moneda
 OR NOT ((r.metodo IN ('TRANSFERENCIA','DEPOSITO') AND c.tipo='BANCO')
 OR (r.metodo='EFECTIVO' AND c.tipo='CAJA') OR (r.metodo='YAPE_PLIN' AND c.tipo='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta real, activa, moneda y medio compatibles obligatorios.'; END IF;
 SELECT cat.id_categoria INTO STRICT v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 WHERE cat.activo AND t.codigo='INGRESO' AND cat.codigo=CASE WHEN v_tipo='CUOTA' THEN 'INGRESO_CUOTA_VENTA' ELSE 'INGRESO_INICIAL_VENTA' END;
 SELECT id_estado_movimiento_financiero INTO STRICT v_estado FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
 SELECT coalesce(sum(monto_aplicado),0) INTO v_monto_aplicado FROM public.pag_aplicaciones_pago WHERE id_pago=r.id_pago AND activo;
 SELECT id_movimiento INTO v_mov FROM public.fin_movimientos WHERE id_pago=r.id_pago;
 IF v_mov IS NOT NULL OR v_monto_aplicado<>0 OR (decision->>'reutilizado')::boolean THEN
   IF v_monto_aplicado=r.monto AND v_mov IS NOT NULL AND EXISTS(
     SELECT 1 FROM public.fin_movimientos fm WHERE fm.id_movimiento=v_mov AND fm.id_cuenta_financiera=p_cuenta
     AND fm.id_categoria=v_categoria AND fm.id_estado_movimiento_financiero=v_estado AND fm.monto=r.monto)
     AND EXISTS(SELECT 1 FROM public.pag_imputaciones_operaciones_v1 op JOIN public.pag_aplicaciones_pago ap USING(id_aplicacion_pago)
       WHERE op.id_pago=r.id_pago AND op.id_solicitud=md5('fin-auto-v1:'||r.id_pago::text)::uuid AND ap.activo)
   THEN RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'reutilizado',true); END IF;
   RAISE EXCEPTION 'CONCILIACION_CONFLICTO|Pago previamente procesado o revertido. Revisar incidencia.';
 END IF;
 a:=public.sp_fin_aplicar_pago_confirmado_v1(p_actor,md5('fin-auto-v1:'||r.id_pago::text)::uuid,r.id_pago,v_tipo,v_cuota,r.monto,'Aplicación automática al confirmar ingreso');
 IF (a->>'activo')::boolean IS DISTINCT FROM true OR (a->>'montoAplicado')::numeric IS DISTINCT FROM r.monto
 THEN RAISE EXCEPTION 'APLICACION_INCOMPLETA|No se pudo aplicar el importe completo.'; END IF;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
 VALUES(v_categoria,p_cuenta,v_estado,r.id_pago,'FIN-PAG-'||r.id_pago::text,r.monto,r.fecha_operacion,r.numero_operacion,
 left('Ingreso por '||lower(v_tipo)||' - '||r.codigo,180),'Confirmación financiera y aplicación automática',p_actor,p_actor,now())
 RETURNING id_movimiento INTO v_mov;
 RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'idAplicacion',a->'idAplicacion');
END $function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v1(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_destino character varying DEFAULT 'TODOS'::character varying)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');
 v_busqueda text:=coalesce(nullif(btrim(p_busqueda),''),'');
 v_total integer;
 v_items jsonb;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso a comprobantes financieros.'; END IF;
 IF p_destino IS NULL OR p_destino NOT IN('TODOS','CUOTA','INICIAL','HISTORICO') OR v_estado NOT IN('TODOS','PENDIENTE','APROBADO','RECHAZADO')
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
    OR length(v_busqueda)>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes incorrectos.'; END IF;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,
      mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      (SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS id_cuenta_declarada,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      COALESCE(titular.nombre_cliente,'') AS nombre_cliente,
      COALESCE(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT count(*)::integer INTO v_total FROM disponibles;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      (SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS id_cuenta_declarada,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      coalesce(titular.nombre_cliente,'') AS nombre_cliente,
      coalesce(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id_voucher DESC),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT * FROM disponibles ORDER BY id_voucher DESC
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) t;

 RETURN jsonb_build_object(
   'items',v_items,'total',v_total,'pagina',p_pagina,'tamano',p_tamano,
   'paginas',greatest(1,ceil(v_total::numeric/p_tamano)::integer));
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_fin_opciones_registro_cuota_v1(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_limite integer DEFAULT 60)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_items jsonb;
 v_metodos jsonb;
 v_busqueda text:=coalesce(btrim(p_busqueda),'');
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.create.'; END IF;
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100
    OR length(v_busqueda)>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Consulta de cuotas inválida.'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.codigo_venta,t.numero_cuota),'[]'::jsonb)
 INTO v_items FROM (
   SELECT v.id_venta,v.codigo AS codigo_venta,
     pp.id_plan_pago,c.id_cuota,c.numero_cuota,c.fecha_vencimiento,
     l.codigo AS lote,ip.nombre AS proyecto,titular.comprador,mon.codigo AS moneda,
     c.monto_cuota,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo_pendiente,
     EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_pagos pg ON pg.id_pago=cc.id_pago JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=pg.id_estado_pago WHERE (pe.codigo='REGISTRADO' OR (pe.codigo='CONFIRMADO' AND pg.monto>coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=pg.id_pago AND a.activo),0))) AND (cc.id_cuota=c.id_cuota OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d WHERE d.id_carga=cc.id_carga AND d.id_cuota=c.id_cuota))) AS en_revision
   FROM public.pag_cuotas c
   JOIN public.pag_planes_pago pp ON pp.id_plan_pago=c.id_plan_pago
     AND pp.es_vigente=true
   JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
     AND ep.codigo='ACTIVO'
   JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
   JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
   JOIN public.inm_lotes l ON l.id_lote=v.id_lote
   JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_monedas mon ON mon.id_moneda=pp.id_moneda
   LEFT JOIN LATERAL (SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS comprador FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente JOIN public.core_personas per ON per.id_persona=cl.id_persona WHERE vc.id_venta=v.id_venta AND vc.titular=true ORDER BY vc.id_cliente LIMIT 1) titular ON true
   WHERE ec.codigo<>'ANULADA'
     AND EXISTS(SELECT 1 FROM public.ven_contratos ct
       JOIN public.cfg_estados_contrato ce ON ce.id_estado_contrato=ct.id_estado_contrato
       WHERE ct.id_venta=v.id_venta AND ce.codigo='VIGENTE'
         AND ct.fecha_firma IS NOT NULL)
     AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR pp.codigo ILIKE '%'||v_busqueda||'%'
       OR l.codigo ILIKE '%'||v_busqueda||'%')
   ORDER BY v.codigo,c.numero_cuota LIMIT p_limite
 ) t;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'idMetodoPago',id_metodo_pago,'codigo',codigo,'nombre',nombre)
   ORDER BY id_metodo_pago),'[]'::jsonb)
 INTO v_metodos FROM public.cfg_metodos_pago WHERE activo=true;
 RETURN jsonb_build_object('items',v_items,'metodos',v_metodos);
END;
$function$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_cuenta_cuota_compatible_v2(bigint,integer,integer),sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(uuid),sgi_finanzas_privado.fn_fin_cuota_grupo_disponible_v2(bigint,bigint,uuid),sgi_finanzas_privado.sp_fin_preparar_cobro_cuotas_v2(bigint,jsonb),sgi_finanzas_privado.sp_fin_registrar_cobro_cuotas_v2(bigint,uuid),sgi_finanzas_privado.sp_fin_decidir_cobro_cuotas_v2(bigint,bigint,boolean,varchar,varchar,bigint),sgi_finanzas_privado.sp_fin_ruta_archivo_cuotas_v2(bigint,bigint,uuid) FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_preparar_cobro_cuotas_v2(bigint,jsonb),sgi_finanzas_privado.sp_fin_ruta_archivo_cuotas_v2(bigint,bigint,uuid) TO sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.sp_finanzas_listar_vouchers_cuotas_v1(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');
 v_busqueda text:=coalesce(nullif(btrim(p_busqueda),''),'');
 v_total integer;
 v_items jsonb;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso a comprobantes financieros.'; END IF;
 IF v_estado NOT IN('TODOS','PENDIENTE','APROBADO','RECHAZADO')
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
    OR length(v_busqueda)>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes incorrectos.'; END IF;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'VOU-CUO-'||to_char(v.fecha_carga AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,6,'0') ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago) THEN 'PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,6,'0') ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,
      mp.nombre AS metodo_pago,p.numero_operacion,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      COALESCE(titular.nombre_cliente,'') AS nombre_cliente,
      COALESCE(obj.archivo_presente,false) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago) AND ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,6,'0')) ILIKE '%'||v_busqueda||'%')
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT count(*)::integer INTO v_total FROM disponibles;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'VOU-CUO-'||to_char(v.fecha_carga AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,6,'0') ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago) THEN 'PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,6,'0') ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,mp.nombre AS metodo_pago,p.numero_operacion,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      coalesce(titular.nombre_cliente,'') AS nombre_cliente,
      coalesce(obj.archivo_presente,false) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago) AND ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,6,'0')) ILIKE '%'||v_busqueda||'%')
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id_voucher DESC),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT * FROM disponibles ORDER BY id_voucher DESC
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) t;

 RETURN jsonb_build_object(
   'items',v_items,'total',v_total,'pagina',p_pagina,'tamano',p_tamano,
   'paginas',greatest(1,ceil(v_total::numeric/p_tamano)::integer));
END;
$function$
;
COMMIT;