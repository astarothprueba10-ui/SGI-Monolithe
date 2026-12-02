-- 183: Observaciones de venta y evidencia auxiliar privada, independiente del comprobante original.
BEGIN;
CREATE TABLE sgi_finanzas_privado.venta_observaciones_v1 (
 id_observacion uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 id_venta bigint NOT NULL REFERENCES public.ven_ventas(id_venta),
 id_comprobante bigint, id_desglose bigint,
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 motivo varchar(500), clave_archivo text UNIQUE, nombre_archivo varchar(255),
 tipo_mime varchar(80), tamanio_bytes bigint,
 creado_en timestamptz NOT NULL DEFAULT now(),
 expira_en timestamptz NOT NULL DEFAULT (now()+interval '15 minutes'),
 observado_en timestamptz,
 CHECK ((clave_archivo IS NULL AND nombre_archivo IS NULL AND tipo_mime IS NULL AND tamanio_bytes IS NULL)
 OR (clave_archivo IS NOT NULL AND nombre_archivo IS NOT NULL AND tipo_mime IS NOT NULL AND tipo_mime IN('application/pdf','image/jpeg','image/png','image/webp') AND tamanio_bytes IS NOT NULL AND tamanio_bytes BETWEEN 1 AND 5242880)),
 CHECK ((observado_en IS NULL AND motivo IS NULL) OR (observado_en IS NOT NULL AND motivo IS NOT NULL AND length(btrim(motivo)) BETWEEN 10 AND 500))
);
CREATE INDEX venta_observaciones_venta_fecha_idx ON sgi_finanzas_privado.venta_observaciones_v1(id_venta,observado_en DESC);
ALTER TABLE sgi_finanzas_privado.venta_observaciones_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_finanzas_privado.venta_observaciones_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

-- IDs de comprobante/desglose conservados como referencias históricas aunque se reinicie un desglose.
CREATE FUNCTION sgi_finanzas_privado.fn_fin_validar_observacion_venta_v1(p_actor bigint,p_venta bigint,p_comprobante bigint,p_desglose bigint)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE m record;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos financieros.'; END IF;
 SELECT mp.estado_revision,mp.id_usuario_registro,ev.codigo estado_venta INTO m
 FROM public.ven_ventas_medios_pago mp JOIN public.ven_ventas v USING(id_venta)
 JOIN public.cfg_estados_venta ev USING(id_estado_venta)
 WHERE mp.id_venta=p_venta FOR UPDATE OF mp;
 IF NOT FOUND OR m.estado_revision IS DISTINCT FROM 'PENDIENTE' OR m.estado_venta IS DISTINCT FROM 'CONTRATADA'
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
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_validar_observacion_venta_v1(bigint,bigint,bigint,bigint) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_preparar_evidencia_observacion_v1(
 p_actor bigint,p_venta bigint,p_comprobante bigint,p_desglose bigint,p_nombre varchar,p_mime varchar,p_tamanio bigint
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE v_id uuid:=gen_random_uuid();v_clave text;
BEGIN
 PERFORM sgi_finanzas_privado.fn_fin_validar_observacion_venta_v1(p_actor,p_venta,p_comprobante,p_desglose);
 IF length(btrim(coalesce(p_nombre,''))) NOT BETWEEN 1 AND 255 OR p_mime IS NULL
 OR p_mime NOT IN('application/pdf','image/jpeg','image/png','image/webp')
 OR p_tamanio IS NULL OR p_tamanio NOT BETWEEN 1 AND 5242880
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|PDF o imagen de hasta 5 MB.'; END IF;
 v_clave:='ventas/observaciones/v-'||p_venta||'/'||v_id::text||'.'||CASE p_mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/png' THEN 'png' WHEN 'image/webp' THEN 'webp' ELSE 'jpg' END;
 INSERT INTO sgi_finanzas_privado.venta_observaciones_v1(id_observacion,id_venta,id_comprobante,id_desglose,id_actor,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes)
 VALUES(v_id,p_venta,p_comprobante,p_desglose,p_actor,v_clave,btrim(p_nombre),p_mime,p_tamanio);
 RETURN jsonb_build_object('idCarga',v_id,'bucket','vouchers-ventas-private','claveArchivo',v_clave,'tipoMime',p_mime,'maxBytes',5242880,'expiresInSeconds',900);
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_observar_cobro_venta_v1(
 p_actor bigint,p_venta bigint,p_comprobante bigint,p_desglose bigint,p_motivo varchar,p_carga uuid
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE r record;v_id uuid;v_motivo text:=btrim(coalesce(p_motivo,''));
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requieren permisos financieros.'; END IF;
 IF length(v_motivo) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Motivo de 10 a 500 caracteres.'; END IF;
 PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=p_venta FOR UPDATE;
 IF p_carga IS NOT NULL THEN
  SELECT * INTO r FROM sgi_finanzas_privado.venta_observaciones_v1 WHERE id_observacion=p_carga FOR UPDATE;
  IF NOT FOUND OR r.id_actor IS DISTINCT FROM p_actor OR r.id_venta IS DISTINCT FROM p_venta
  OR r.id_comprobante IS DISTINCT FROM p_comprobante OR r.id_desglose IS DISTINCT FROM p_desglose OR r.clave_archivo IS NULL
  THEN RAISE EXCEPTION 'CARGA_NO_AUTORIZADA|Evidencia ajena o inexistente.'; END IF;
  IF r.observado_en IS NOT NULL THEN
   IF r.motivo=v_motivo THEN RETURN jsonb_build_object('idObservacion',p_carga,'estado','OBSERVADO','reutilizado',true); END IF;
   RAISE EXCEPTION 'CARGA_NO_AUTORIZADA|Evidencia ya utilizada.';
  END IF;
  IF r.expira_en<now() THEN RAISE EXCEPTION 'CARGA_EXPIRADA|Vuelve a seleccionar el archivo.'; END IF;
  IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private' AND o.name=r.clave_archivo
      AND o.archived_at IS NULL AND o.is_delete_marker=false AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
      AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes)
  THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|No se completó la carga privada.'; END IF;
 END IF;
 PERFORM sgi_finanzas_privado.fn_fin_validar_observacion_venta_v1(p_actor,p_venta,p_comprobante,p_desglose);
 IF p_desglose IS NOT NULL THEN
  PERFORM public.sp_fin_revisar_desglose_venta_v1(p_actor,p_desglose,false,v_motivo::varchar);
 ELSIF p_comprobante IS NOT NULL THEN
  PERFORM public.sp_fin_revisar_comprobante_venta_v1(p_actor,p_venta,p_comprobante,false,v_motivo::varchar);
 END IF;
 IF p_carga IS NULL THEN
  INSERT INTO sgi_finanzas_privado.venta_observaciones_v1(id_venta,id_comprobante,id_desglose,id_actor,motivo,observado_en)
  VALUES(p_venta,p_comprobante,p_desglose,p_actor,v_motivo,now()) RETURNING id_observacion INTO v_id;
 ELSE
  UPDATE sgi_finanzas_privado.venta_observaciones_v1 SET motivo=v_motivo,observado_en=now()
  WHERE id_observacion=p_carga RETURNING id_observacion INTO v_id;
 END IF;
 RETURN jsonb_build_object('idObservacion',v_id,'estado','OBSERVADO','dineroConfirmado',false);
END $$;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_listar_observaciones_venta_v1(p_actor bigint,p_venta bigint)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 RETURN jsonb_build_object('items',coalesce((SELECT jsonb_agg(jsonb_build_object('idObservacion',o.id_observacion,'idComprobante',o.id_comprobante,
 'idDesglose',o.id_desglose,'motivo',o.motivo,'fecha',o.observado_en,'nombreArchivo',o.nombre_archivo) ORDER BY o.observado_en DESC)
 FROM sgi_finanzas_privado.venta_observaciones_v1 o WHERE o.id_venta=p_venta AND o.observado_en IS NOT NULL),'[]'::jsonb));
END $$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_leer_evidencia_observacion_v1(p_actor bigint,p_venta bigint,p_observacion uuid)
 RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE r jsonb;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 SELECT jsonb_build_object('bucket','vouchers-ventas-private','clave_archivo',clave_archivo,'nombre_archivo',nombre_archivo,'tipo_mime',tipo_mime) INTO r
 FROM sgi_finanzas_privado.venta_observaciones_v1 WHERE id_venta=p_venta AND id_observacion=p_observacion AND observado_en IS NOT NULL AND clave_archivo IS NOT NULL;
 IF r IS NULL THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|Evidencia de observación no disponible.'; END IF;
 RETURN r;
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_preparar_evidencia_observacion_v1(bigint,bigint,bigint,bigint,varchar,varchar,bigint),
 sgi_finanzas_privado.sp_fin_observar_cobro_venta_v1(bigint,bigint,bigint,bigint,varchar,uuid),
 sgi_finanzas_privado.sp_fin_listar_observaciones_venta_v1(bigint,bigint),
 sgi_finanzas_privado.sp_fin_leer_evidencia_observacion_v1(bigint,bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_preparar_evidencia_observacion_v1(bigint,bigint,bigint,bigint,varchar,varchar,bigint),
 sgi_finanzas_privado.sp_fin_observar_cobro_venta_v1(bigint,bigint,bigint,bigint,varchar,uuid),
 sgi_finanzas_privado.sp_fin_listar_observaciones_venta_v1(bigint,bigint),
 sgi_finanzas_privado.sp_fin_leer_evidencia_observacion_v1(bigint,bigint,uuid) TO sigi_app_user,sgi_backend_user;

-- La venta antigua sin comprobante también muestra la última observación en la bandeja.
CREATE FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_con_observacion_v1(
 p_actor bigint,p_busqueda varchar,p_pagina integer,p_tamano integer
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE r jsonb;items jsonb;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 r:=public.sp_fin_ventas_cobros_pendientes_v1(p_actor,p_busqueda,p_pagina,p_tamano);
 SELECT coalesce(jsonb_agg(
   CASE WHEN o.motivo IS NOT NULL THEN i.item||jsonb_build_object('ultimaDecision','OBSERVADO','observacion',o.motivo)
   ELSE i.item END ORDER BY i.orden),'[]'::jsonb) INTO items
 FROM jsonb_array_elements(r->'items') WITH ORDINALITY i(item,orden)
 LEFT JOIN LATERAL (
   SELECT ob.motivo FROM sgi_finanzas_privado.venta_observaciones_v1 ob
   WHERE ob.id_venta=(i.item->>'idVenta')::bigint AND ob.observado_en IS NOT NULL
     AND ob.id_comprobante IS NULL AND ob.id_desglose IS NULL
   ORDER BY ob.observado_en DESC,ob.id_observacion LIMIT 1
 ) o ON (i.item->>'comprobantes')::integer=0;
 RETURN jsonb_set(r,'{items}',items);
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_con_observacion_v1(bigint,varchar,integer,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_con_observacion_v1(bigint,varchar,integer,integer) TO sigi_app_user,sgi_backend_user;
COMMIT;
