-- 231: evidencia de prepago y prevalidacion. No registra ni confirma ingresos.
BEGIN;
SET LOCAL lock_timeout='5s';

CREATE TABLE sgi_finanzas_privado.pag_evidencias_prepago_v1 (
 id_carga uuid PRIMARY KEY,
 id_solicitud uuid NOT NULL REFERENCES sgi_finanzas_privado.pag_solicitudes_prepago_v1(id_solicitud),
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 numero_version integer NOT NULL CHECK(numero_version>0),
 estado text NOT NULL DEFAULT 'PREPARADA' CHECK(estado IN
    ('PREPARADA','RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA','EXPIRADA')),
 id_metodo_pago integer NOT NULL REFERENCES public.cfg_metodos_pago(id_metodo_pago),
 fecha_declarada date NOT NULL,
 numero_declarado text NOT NULL CHECK(length(btrim(numero_declarado)) BETWEEN 1 AND 100),
 monto_declarado numeric(14,2) NOT NULL CHECK(monto_declarado>0),
 nombre_archivo text NOT NULL CHECK(length(nombre_archivo) BETWEEN 1 AND 180),
 tipo_mime text NOT NULL CHECK(tipo_mime IN ('application/pdf','image/jpeg','image/png','image/webp')),
 tamanio_bytes bigint NOT NULL CHECK(tamanio_bytes BETWEEN 1 AND 5242880),
 clave_archivo text NOT NULL UNIQUE,
 creado_en timestamptz NOT NULL DEFAULT now(),
 expira_en timestamptz NOT NULL,
 recibido_en timestamptz,
 revisado_en timestamptz,
 id_revisor bigint REFERENCES public.seg_usuarios(id_usuario),
 mensaje text CHECK(mensaje IS NULL OR length(btrim(mensaje)) BETWEEN 1 AND 500),
 id_cuenta_verificada bigint REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera),
 fecha_verificada date,
 numero_verificado text CHECK(numero_verificado IS NULL OR length(btrim(numero_verificado)) BETWEEN 1 AND 100),
 monto_verificado numeric(14,2) CHECK(monto_verificado>0),
 UNIQUE(id_solicitud,numero_version),
 CHECK(expira_en>creado_en),
 CHECK((estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA'))=(recibido_en IS NOT NULL)),
 CHECK((estado IN ('OBSERVADA','RECHAZADA','VERIFICADA'))=(revisado_en IS NOT NULL AND id_revisor IS NOT NULL)),
 CHECK(estado NOT IN ('OBSERVADA','RECHAZADA') OR mensaje IS NOT NULL),
 CHECK((estado='VERIFICADA' AND id_cuenta_verificada IS NOT NULL AND fecha_verificada IS NOT NULL
         AND numero_verificado IS NOT NULL AND monto_verificado IS NOT NULL)
    OR (estado<>'VERIFICADA' AND id_cuenta_verificada IS NULL AND fecha_verificada IS NULL
         AND numero_verificado IS NULL AND monto_verificado IS NULL))
);
CREATE UNIQUE INDEX ux_prepago_evidencia_activa_v1 ON sgi_finanzas_privado.pag_evidencias_prepago_v1(id_solicitud)
 WHERE estado IN ('PREPARADA','RECIBIDA','VERIFICADA');
CREATE UNIQUE INDEX ux_prepago_evidencia_banco_v1 ON sgi_finanzas_privado.pag_evidencias_prepago_v1
 (id_cuenta_verificada,fecha_verificada,lower(btrim(numero_verificado))) WHERE estado='VERIFICADA';
CREATE INDEX ix_prepago_evidencia_actor_v1 ON sgi_finanzas_privado.pag_evidencias_prepago_v1(id_actor);
CREATE INDEX ix_prepago_evidencia_revisor_v1 ON sgi_finanzas_privado.pag_evidencias_prepago_v1(id_revisor);
CREATE INDEX ix_prepago_evidencia_metodo_v1 ON sgi_finanzas_privado.pag_evidencias_prepago_v1(id_metodo_pago);
ALTER TABLE sgi_finanzas_privado.pag_evidencias_prepago_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE sgi_finanzas_privado.pag_evidencias_prepago_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE FUNCTION sgi_finanzas_privado.fn_prepago_extension_v1(p_nombre text,p_mime text,p_bytes bigint)
RETURNS text LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE ext text;
BEGIN
 ext:=CASE p_mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg'
       WHEN 'image/png' THEN 'png' WHEN 'image/webp' THEN 'webp' END;
 IF ext IS NULL OR p_bytes IS NULL OR p_bytes NOT BETWEEN 1 AND 5242880
   OR p_nombre IS NULL OR length(btrim(p_nombre)) NOT BETWEEN 1 AND 180
   OR p_nombre ~ '[[:cntrl:]/]' OR strpos(p_nombre,chr(92))>0
   OR NOT (lower(p_nombre) LIKE '%.'||ext OR (ext='jpg' AND lower(p_nombre) LIKE '%.jpeg'))
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Comprobante invalido.'; END IF;
 RETURN ext;
END $$;

CREATE FUNCTION sgi_finanzas_privado.fn_prepago_evidencia_json_v1(
 e sgi_finanzas_privado.pag_evidencias_prepago_v1)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT jsonb_build_object('idCarga',e.id_carga,'idSolicitud',e.id_solicitud,'version',e.numero_version,
 'estado',e.estado,'fechaDeclarada',e.fecha_declarada,'montoDeclarado',e.monto_declarado,
 'fechaVerificada',e.fecha_verificada,'montoVerificado',e.monto_verificado,'mensaje',e.mensaje,
 'pagoRegistrado',false,'aplicado',false)
$$;

-- Solo para uso del servidor: validar identidad y venta, nunca confiar en datos del navegador.
CREATE FUNCTION sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor bigint,p_solicitud uuid)
RETURNS sgi_finanzas_privado.pag_solicitudes_prepago_v1
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE r jsonb; a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
BEGIN
 r:=public.sp_portal_cliente_resumen_v1(p_actor);
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1
  WHERE id_solicitud=p_solicitud AND id_actor=p_actor;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(r->'operaciones') x(value)
   WHERE (x.value->>'id_venta')::bigint=a.id_venta)
 THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Cotizacion no disponible.'; END IF;
 IF a.estado NOT IN ('CONFORME','EN_REVISION','OBSERVADA') OR a.conformidad_en IS NULL OR a.id_pago IS NOT NULL
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|La solicitud no admite evidencia.'; END IF;
 RETURN a;
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(
 p_actor bigint,p_solicitud uuid,p_carga uuid,p_metodo integer,p_fecha date,p_numero text,
 p_monto numeric,p_nombre text,p_mime text,p_bytes bigint)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 ext text; lote bigint; v_version integer; v_numero text:=lower(btrim(p_numero));
BEGIN
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,p_solicitud);
 ext:=sgi_finanzas_privado.fn_prepago_extension_v1(p_nombre,p_mime,p_bytes);
 IF p_carga IS NULL OR p_fecha IS NULL OR NOT isfinite(p_fecha)
  OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date OR p_fecha<(now() AT TIME ZONE 'America/Lima')::date-365
  OR p_monto IS NULL OR p_monto<=0 OR p_monto>=1000000000000 OR p_monto<>round(p_monto,2)
  OR p_monto::text IN ('NaN','Infinity','-Infinity') OR v_numero IS NULL OR length(v_numero) NOT BETWEEN 1 AND 100
  OR NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE id_metodo_pago=p_metodo
    AND activo AND requiere_voucher AND requiere_numero_operacion)
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Datos bancarios invalidos.'; END IF;
 SELECT id_lote INTO lote FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE;
 PERFORM 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=p_solicitud FOR UPDATE;
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,p_solicitud);
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET estado='EXPIRADA'
 WHERE id_solicitud=p_solicitud AND estado='PREPARADA' AND expira_en<=now();
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF FOUND THEN
   IF e.id_actor<>p_actor OR e.id_solicitud<>p_solicitud OR e.estado<>'PREPARADA'
      OR e.id_metodo_pago<>p_metodo OR e.fecha_declarada<>p_fecha OR e.numero_declarado<>v_numero
      OR e.monto_declarado<>p_monto OR e.nombre_archivo<>btrim(p_nombre)
      OR e.tipo_mime<>p_mime OR e.tamanio_bytes<>p_bytes
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga no disponible.'; END IF;
 ELSE
   IF EXISTS(SELECT 1 FROM sgi_finanzas_privado.pag_evidencias_prepago_v1
      WHERE id_solicitud=p_solicitud AND estado IN ('PREPARADA','RECIBIDA','VERIFICADA'))
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Existe una evidencia activa.'; END IF;
   SELECT coalesce(max(numero_version),0)+1 INTO v_version FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_solicitud=p_solicitud;
   INSERT INTO sgi_finanzas_privado.pag_evidencias_prepago_v1
   (id_carga,id_solicitud,id_actor,numero_version,id_metodo_pago,fecha_declarada,numero_declarado,monto_declarado,
    nombre_archivo,tipo_mime,tamanio_bytes,clave_archivo,expira_en)
   VALUES(p_carga,p_solicitud,p_actor,v_version,p_metodo,p_fecha,v_numero,p_monto,btrim(p_nombre),p_mime,p_bytes,
    'ventas/p-'||a.id_venta||'/l-'||lote||'/'||p_carga::text||'.'||ext,now()+interval '30 minutes')
   RETURNING * INTO e;
 END IF;
 RETURN jsonb_build_object('idCarga',e.id_carga,'bucket','vouchers-ventas-private','claveArchivo',e.clave_archivo,
   'tipoMime',e.tipo_mime,'maxBytes',5242880,'expiresInSeconds',greatest(0,floor(extract(epoch FROM e.expira_en-now()))::integer),
   'destino','PREPAGO','pagoRegistrado',false);
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga duplicada.';
END $$;

CREATE FUNCTION sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e sgi_finanzas_privado.pag_evidencias_prepago_v1)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
 SELECT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private'
  AND o.name=e.clave_archivo AND o.archived_at IS NULL AND o.is_delete_marker=false
  AND lower(coalesce(o.metadata->>'mimetype',''))=e.tipo_mime AND o.metadata->>'size'=e.tamanio_bytes::text)
$$;

CREATE FUNCTION sgi_finanzas_privado.sp_portal_prepago_registrar_evidencia_v1(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
BEGIN
 PERFORM public.sp_portal_cliente_resumen_v1(p_actor);
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga AND id_actor=p_actor;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Carga no disponible.'; END IF;
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,e.id_solicitud);
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE;
 PERFORM 1 FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=a.id_solicitud FOR UPDATE;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga AND id_actor=p_actor FOR UPDATE;
 a:=sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(p_actor,e.id_solicitud);
 IF e.estado IN ('RECIBIDA','OBSERVADA','RECHAZADA','VERIFICADA') THEN RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e); END IF;
 IF e.estado<>'PREPARADA' OR e.expira_en<=now() THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Carga vencida.'; END IF;
 IF NOT sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e)
 THEN RAISE EXCEPTION 'PREPAGO_ARCHIVO_NO_EXISTE|Archivo no coincide con la autorizacion.'; END IF;
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET estado='RECIBIDA',recibido_en=now() WHERE id_carga=p_carga RETURNING * INTO e;
 RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e);
END $$;

-- Revisa evidencia, no registra caja. Se conserva una version por intento.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(
 p_actor bigint,p_carga uuid,p_estado text,p_mensaje text,p_cuenta bigint,
 p_fecha date,p_numero text,p_monto numeric)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 v_mensaje text:=nullif(btrim(p_mensaje),''); v_numero text:=lower(btrim(p_numero));
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 IF p_estado IS NULL OR p_estado NOT IN ('OBSERVADA','RECHAZADA','VERIFICADA')
   OR length(coalesce(v_mensaje,''))>500 OR (p_estado<>'VERIFICADA' AND
   (v_mensaje IS NULL OR p_cuenta IS NOT NULL OR p_fecha IS NOT NULL OR p_numero IS NOT NULL OR p_monto IS NOT NULL))
 THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Revision invalida.'; END IF;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Evidencia no disponible.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=a.id_venta FOR UPDATE;
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=a.id_plan_origen FOR UPDATE;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud FOR UPDATE;
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga FOR UPDATE;
 IF e.estado=p_estado AND e.id_revisor=p_actor AND e.mensaje IS NOT DISTINCT FROM v_mensaje
   AND e.id_cuenta_verificada IS NOT DISTINCT FROM p_cuenta AND e.fecha_verificada IS NOT DISTINCT FROM p_fecha
   AND e.numero_verificado IS NOT DISTINCT FROM v_numero AND e.monto_verificado IS NOT DISTINCT FROM p_monto
 THEN RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e); END IF;
 IF e.estado<>'RECIBIDA' OR a.id_pago IS NOT NULL OR a.estado NOT IN ('CONFORME','EN_REVISION','OBSERVADA')
 THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Evidencia ya revisada o solicitud cerrada.'; END IF;
 IF p_estado='VERIFICADA' THEN
   IF p_fecha IS NULL OR NOT isfinite(p_fecha) OR p_fecha>(now() AT TIME ZONE 'America/Lima')::date
      OR v_numero IS NULL OR length(v_numero) NOT BETWEEN 1 AND 100 OR p_monto IS NULL
      OR p_monto<=0 OR p_monto>=1000000000000 OR p_monto<>round(p_monto,2)
      OR p_monto::text IN ('NaN','Infinity','-Infinity')
      OR NOT EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c WHERE c.id_cuenta_financiera=p_cuenta
         AND c.activo AND c.permite_ingresos AND c.id_moneda=a.id_moneda)
   THEN RAISE EXCEPTION 'PREPAGO_DATOS_INVALIDOS|Datos bancarios verificados invalidos.'; END IF;
   IF NOT sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e)
   THEN RAISE EXCEPTION 'PREPAGO_ARCHIVO_NO_EXISTE|Evidencia privada no disponible.'; END IF;
   -- Los flujos anteriores todavia no comparten este bloqueo; repetir al aplicar.
   PERFORM pg_advisory_xact_lock(hashtextextended('PREPAGO-BANCO:'||p_cuenta||':'||p_fecha||':'||v_numero,0));
   IF EXISTS(SELECT 1 FROM public.pag_pagos p JOIN public.cfg_estados_pago st USING(id_estado_pago)
     WHERE st.codigo<>'ANULADO' AND lower(btrim(p.numero_operacion))=v_numero
       AND (p.id_venta=a.id_venta OR (p.fecha_operacion AT TIME ZONE 'America/Lima')::date=p_fecha
         AND (p.id_cuenta_declarada=p_cuenta OR EXISTS(SELECT 1 FROM public.fin_movimientos fm
           WHERE fm.id_pago=p.id_pago AND fm.id_cuenta_financiera=p_cuenta))))
   THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion bancaria ya registrada; conciliar manualmente.'; END IF;
 END IF;
 UPDATE sgi_finanzas_privado.pag_evidencias_prepago_v1 SET estado=p_estado,revisado_en=now(),id_revisor=p_actor,
    mensaje=v_mensaje,id_cuenta_verificada=p_cuenta,fecha_verificada=p_fecha,numero_verificado=v_numero,monto_verificado=p_monto
 WHERE id_carga=p_carga RETURNING * INTO e;
 RETURN sgi_finanzas_privado.fn_prepago_evidencia_json_v1(e)||
   jsonb_build_object('requiereRecotizacion',p_estado='VERIFICADA' AND
     (e.fecha_verificada IS DISTINCT FROM a.fecha_corte OR e.monto_verificado IS DISTINCT FROM a.monto_declarado));
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'PREPAGO_CONFLICTO|Operacion bancaria duplicada.';
END $$;

-- Prevalidacion, no escritura de dinero. No concede autorizacion de aplicacion.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_prepago_prevalidar_aplicacion_v1(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE e sgi_finanzas_privado.pag_evidencias_prepago_v1%ROWTYPE;
 a sgi_finanzas_privado.pag_solicitudes_prepago_v1%ROWTYPE;
 p sgi_finanzas_privado.pag_politicas_prepago_v1%ROWTYPE;
 b jsonb; motivos jsonb:='[]'::jsonb; n numeric;
BEGIN
 PERFORM sgi_finanzas_privado.fn_prepago_permiso_finanzas_v1(p_actor,true);
 SELECT * INTO e FROM sgi_finanzas_privado.pag_evidencias_prepago_v1 WHERE id_carga=p_carga;
 IF NOT FOUND THEN RAISE EXCEPTION 'PREPAGO_NO_ENCONTRADO|Evidencia no disponible.'; END IF;
 SELECT * INTO a FROM sgi_finanzas_privado.pag_solicitudes_prepago_v1 WHERE id_solicitud=e.id_solicitud;
 IF e.estado<>'VERIFICADA' THEN motivos:=motivos||jsonb_build_array('EVIDENCIA_NO_VERIFICADA'); END IF;
 IF a.estado<>'CONFORME' OR a.id_pago IS NOT NULL THEN motivos:=motivos||jsonb_build_array('SOLICITUD_NO_DISPONIBLE'); END IF;
 IF e.fecha_verificada IS DISTINCT FROM a.fecha_corte OR e.monto_verificado IS DISTINCT FROM a.monto_declarado
 THEN motivos:=motivos||jsonb_build_array('REQUIERE_RECOTIZACION'); END IF;
 IF a.fecha_corte<>(now() AT TIME ZONE 'America/Lima')::date THEN motivos:=motivos||jsonb_build_array('RECONSTRUCCION_FECHA_BANCARIA_PENDIENTE'); END IF;
 IF NOT sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(e) THEN motivos:=motivos||jsonb_build_array('ARCHIVO_NO_DISPONIBLE'); END IF;
 IF e.estado='VERIFICADA' AND NOT EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c
   WHERE c.id_cuenta_financiera=e.id_cuenta_verificada AND c.activo AND c.permite_ingresos AND c.id_moneda=a.id_moneda)
 THEN motivos:=motivos||jsonb_build_array('CUENTA_NO_DISPONIBLE'); END IF;
 BEGIN
   p:=sgi_finanzas_privado.fn_prepago_politica_habilitada_v1();
   IF p.codigo<>a.codigo_politica OR p.reglas IS DISTINCT FROM a.politica_snapshot
   THEN motivos:=motivos||jsonb_build_array('POLITICA_CAMBIO'); END IF;
 EXCEPTION WHEN raise_exception THEN
   IF SQLERRM NOT LIKE 'PREPAGO_POLITICA_NO_APROBADA|%' THEN RAISE; END IF;
   motivos:=motivos||jsonb_build_array('POLITICA_NO_APROBADA');
 END;
 IF jsonb_array_length(motivos)=0 THEN
   BEGIN
     b:=sgi_finanzas_privado.sp_portal_prepago_proyeccion_fecha_v1(a.id_actor,a.id_venta,a.modalidad,
       CASE WHEN a.modalidad='LIQUIDACION_TOTAL' THEN NULL ELSE a.capital_extraordinario END);
     b:=(b-'advertencia'-'politica')||jsonb_build_object('codigoPolitica',p.codigo,'pagoHabilitado',false);
     IF b IS DISTINCT FROM a.simulacion THEN motivos:=motivos||jsonb_build_array('BASE_FINANCIERA_CAMBIO'); END IF;
   EXCEPTION WHEN raise_exception THEN
     IF SQLERRM NOT LIKE 'PREPAGO_%' AND SQLERRM NOT LIKE 'PORTAL_%' THEN RAISE; END IF;
     motivos:=motivos||jsonb_build_array('REQUIERE_CONCILIACION');
   END;
 END IF;
 n:=a.capital_extraordinario+a.interes_devengado+a.monto_obligaciones_previas;
 IF n<>a.monto_declarado THEN motivos:=motivos||jsonb_build_array('DISTRIBUCION_INCONSISTENTE'); END IF;
 RETURN jsonb_build_object('idSolicitud',a.id_solicitud,'idCarga',e.id_carga,
    'controlesPreliminaresSuperados',jsonb_array_length(motivos)=0,'motivos',motivos,
    'montoVerificado',e.monto_verificado,'capitalExtraordinario',a.capital_extraordinario,
    'interesDevengado',a.interes_devengado,'obligacionesPrevias',a.monto_obligaciones_previas,
    'pagoHabilitado',false,'aplicado',false,'advertencia','Prevalidacion informativa; falta aplicacion atomica y adaptacion de lectores.');
END $$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_prepago_extension_v1(text,text,bigint),
 sgi_finanzas_privado.fn_prepago_evidencia_json_v1(sgi_finanzas_privado.pag_evidencias_prepago_v1),
 sgi_finanzas_privado.fn_prepago_cotizacion_propia_v1(bigint,uuid),
 sgi_finanzas_privado.fn_prepago_archivo_disponible_v1(sgi_finanzas_privado.pag_evidencias_prepago_v1),
 sgi_finanzas_privado.sp_portal_prepago_preparar_evidencia_v1(bigint,uuid,uuid,integer,date,text,numeric,text,text,bigint),
 sgi_finanzas_privado.sp_portal_prepago_registrar_evidencia_v1(bigint,uuid),
 sgi_finanzas_privado.sp_fin_prepago_revisar_evidencia_v1(bigint,uuid,text,text,bigint,date,text,numeric),
 sgi_finanzas_privado.sp_fin_prepago_prevalidar_aplicacion_v1(bigint,uuid)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
-- No GRANT hasta habilitacion de cotizaciones y prueba integral.
COMMIT;
