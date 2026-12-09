-- 302: versionado de propuestas de política y vista previa financiera del expediente.
-- No habilita retenciones, no altera el trigger histórico ni efectúa movimientos.
BEGIN;
CREATE TABLE sgi_asesores_privado.politicas_retencion_borrador (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 desde date NOT NULL,
 tasa numeric(7,4) NOT NULL CHECK(tasa BETWEEN 0 AND 100),
 sustento text NOT NULL CHECK(length(btrim(sustento)) BETWEEN 40 AND 1000),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_asesores_privado.politicas_retencion_borrador ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.politicas_retencion_borrador FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
CREATE FUNCTION public.sp_crm_politicas_retencion_borrador_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false)
 OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false))
 THEN RAISE EXCEPTION 'DENEGADO|No tiene permiso para consultar propuestas de retención.'; END IF;
 RETURN jsonb_build_object('habilitada',false,'versiones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'desde',desde,'tasa',tasa,'sustento',sustento,'actor',actor,'creadoEn',creado_en,'estado','BORRADOR') ORDER BY id DESC) FROM sgi_asesores_privado.politicas_retencion_borrador),'[]'::jsonb));
END $$;
CREATE FUNCTION public.sp_crm_politica_retencion_borrador_crear_v1(p_actor bigint,p_desde date,p_tasa numeric,p_sustento text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE r sgi_asesores_privado.politicas_retencion_borrador%ROWTYPE;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia puede registrar propuestas.'; END IF;
 IF p_desde IS NULL OR p_desde<(now() AT TIME ZONE 'America/Lima')::date OR p_tasa IS NULL OR p_tasa NOT BETWEEN 0 AND 100 OR p_tasa<>round(p_tasa,4) OR length(btrim(coalesce(p_sustento,''))) NOT BETWEEN 40 AND 1000
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Indique tasa, fecha futura o actual y sustento de 40 a 1000 caracteres.'; END IF;
 INSERT INTO sgi_asesores_privado.politicas_retencion_borrador(desde,tasa,sustento,actor) VALUES(p_desde,p_tasa,btrim(p_sustento),p_actor) RETURNING * INTO r;
 RETURN jsonb_build_object('id',r.id,'estado','BORRADOR','habilitada',false);
END $$;
CREATE FUNCTION public.sp_crm_previsualizar_retencion_v1(p_actor bigint,p_solicitud bigint,p_version integer,p_politica bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; r jsonb; p sgi_asesores_privado.politicas_retencion_borrador%ROWTYPE; c record; pago jsonb; abonado numeric; total numeric:=0; moneda text; items jsonb:='[]'::jsonb; revisar boolean:=false;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false)
 OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false))
 THEN RAISE EXCEPTION 'DENEGADO|No tiene permiso para evaluar retenciones.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion::varchar,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|Expediente no accesible.'; END IF;
 IF s.version IS DISTINCT FROM p_version THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Actualice el expediente.'; END IF;
 IF s.tipo_operacion<>'VENTA' OR s.categoria_motivo<>'DESISTIMIENTO_CLIENTE' OR s.estado IN ('EJECUTADA','CANCELADA','RECHAZADA') THEN
 RETURN jsonb_build_object('estado','NO_APLICA','habilitada',false); END IF;
 r:=public.fn_crm_resumen_financiero_anulacion_v1('VENTA'::varchar,s.id_venta);
 abonado:=(r->>'importeConfirmado')::numeric; moneda:=r->>'moneda';
 IF abonado IS NULL OR abonado<0 OR moneda IS NULL OR abonado IS DISTINCT FROM (r->>'importeConciliado')::numeric
 OR coalesce((r->>'importeEnRevision')::numeric,-1)<>0 OR coalesce((r->>'declaracionesPendientes')::bigint,-1)<>0 OR coalesce((r->>'desglosesPendientes')::bigint,-1)<>0 THEN
 RETURN jsonb_build_object('estado','REQUIERE_CONCILIACION','habilitada',false,'motivo','Cobros del cliente pendientes o inconsistentes.'); END IF;
 FOR c IN SELECT co.id_comision,co.codigo,co.monto_comision_final,co.fecha_pago,ec.codigo AS estado,m.codigo AS moneda
 FROM public.com_comisiones co JOIN public.com_ventas_asesores va USING(id_venta_asesor)
 JOIN public.cfg_estados_comision ec USING(id_estado_comision) JOIN public.cfg_monedas m ON m.id_moneda=co.id_moneda
 WHERE va.id_venta=s.id_venta ORDER BY co.id_comision
 LOOP
 pago:=sgi_asesores_privado.desembolso_comision(c.id_comision);
 IF coalesce((pago->>'pendientes')::bigint,-1)<>0 OR coalesce((pago->>'inconsistentes')::bigint,-1)<>0 OR (pago->>'confirmado') IS NULL THEN revisar:=true;
 ELSIF c.estado='PAGADA' AND c.fecha_pago IS NOT NULL AND (pago->>'confirmado')::numeric=c.monto_comision_final AND c.moneda=moneda AND c.monto_comision_final>0 THEN total:=total+c.monto_comision_final;
 ELSIF c.estado IN ('PENDIENTE','APROBADA','ANULADA') AND c.fecha_pago IS NULL AND (pago->>'confirmado')::numeric=0 THEN NULL;
 ELSE revisar:=true; END IF;
 items:=items||jsonb_build_array(jsonb_build_object('id',c.id_comision,'codigo',c.codigo,'estado',c.estado,'moneda',c.moneda,'confirmado',(pago->>'confirmado')::numeric));
 END LOOP;
 IF revisar THEN RETURN jsonb_build_object('estado','REQUIERE_CONCILIACION','habilitada',false,'motivo','Comisiones con desembolso pendiente, inconsistente o en otra moneda.','comisiones',items); END IF;
 IF p_politica IS NOT NULL THEN
 SELECT * INTO p FROM sgi_asesores_privado.politicas_retencion_borrador WHERE id=p_politica;
 IF NOT FOUND THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Borrador inexistente.'; END IF;
 END IF;
 RETURN sgi_asesores_privado.calcular_retencion_desistimiento_v1(abonado,total,p.tasa,true)
 ||jsonb_build_object('habilitada',false,'moneda',moneda,'idPolitica',p.id,'desdePropuesto',p.desde,'comisiones',items,'versionExpediente',s.version,'nota','Simulación no vinculante: requiere política aprobada, contrato y evaluación legal.');
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_politicas_retencion_borrador_listar_v1(bigint),public.sp_crm_politica_retencion_borrador_crear_v1(bigint,date,numeric,text),public.sp_crm_previsualizar_retencion_v1(bigint,bigint,integer,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_politicas_retencion_borrador_listar_v1(bigint),public.sp_crm_politica_retencion_borrador_crear_v1(bigint,date,numeric,text),public.sp_crm_previsualizar_retencion_v1(bigint,bigint,integer,bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
