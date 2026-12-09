-- Bloque 2: motor de comisiones. Inicialmente deshabilitado. No registra egresos.
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT IF EXISTS seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR','ASESOR_ACTIVAR'));
CREATE TABLE sgi_asesores_privado.motor (
 unico boolean PRIMARY KEY DEFAULT true CHECK(unico),
 habilitado boolean NOT NULL DEFAULT false,
 corte timestamptz,
 actualizado_por bigint REFERENCES public.seg_usuarios(id_usuario),
 actualizado_en timestamptz NOT NULL DEFAULT now(),
 motivo text,
 CHECK(NOT habilitado OR corte IS NOT NULL)
);
INSERT INTO sgi_asesores_privado.motor(unico) VALUES(true);
CREATE TABLE sgi_asesores_privado.motor_eventos (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 habilitado boolean NOT NULL,corte timestamptz,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT now(),motivo text NOT NULL
);
CREATE TABLE sgi_asesores_privado.evaluaciones_venta (
 id_venta bigint PRIMARY KEY REFERENCES public.ven_ventas(id_venta),
 estado text NOT NULL CHECK(estado IN ('PENDIENTE','GENERADA','SIN_COMISION','INCIDENCIA')),
 detalle jsonb NOT NULL,
 origen text NOT NULL CHECK(origen IN ('AUTOMATICO','REGULARIZACION')),
 actor bigint REFERENCES public.seg_usuarios(id_usuario),
 motivo text, evaluada_en timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_asesores_privado.motor ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.motor_eventos ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.evaluaciones_venta ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.motor,sgi_asesores_privado.motor_eventos,sgi_asesores_privado.evaluaciones_venta FROM PUBLIC,anon,authenticated;
ALTER TABLE public.com_comisiones ADD COLUMN IF NOT EXISTS snapshot_motor jsonb;
ALTER TABLE public.com_comisiones ADD COLUMN IF NOT EXISTS fecha_elegibilidad timestamptz;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.elegibilidad(p_venta bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE v public.ven_ventas%ROWTYPE; con public.ven_contratos%ROWTYPE; plan public.pag_planes_pago%ROWTYPE;
 modalidad text; estado text; credito numeric:=0; cobrado numeric:=0; requerido numeric:=0;
 hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 SELECT * INTO v FROM public.ven_ventas WHERE id_venta=p_venta;
 IF NOT FOUND THEN RETURN jsonb_build_object('elegible',false,'motivo','VENTA_INEXISTENTE'); END IF;
 SELECT codigo INTO estado FROM public.cfg_estados_venta WHERE id_estado_venta=v.id_estado_venta;
 SELECT codigo INTO modalidad FROM public.cfg_modalidades_venta WHERE id_modalidad_venta=v.id_modalidad_venta;
 IF estado<>'CONTRATADA' OR modalidad NOT IN ('CONTADO','FINANCIADA') OR v.precio_venta<=0 THEN
   RETURN jsonb_build_object('elegible',false,'motivo','VENTA_NO_FORMALIZADA_O_MODALIDAD_NO_APLICABLE');
 END IF;
 IF EXISTS(SELECT 1 FROM public.crm_solicitudes_anulacion s WHERE s.id_venta=p_venta AND s.estado NOT IN ('RECHAZADA','CANCELADA')) THEN
   RETURN jsonb_build_object('elegible',false,'motivo','ANULACION_EN_CURSO_O_EJECUTADA');
 END IF;
 SELECT c.* INTO con FROM public.ven_contratos c JOIN public.cfg_estados_contrato e USING(id_estado_contrato)
 WHERE c.id_venta=p_venta AND e.codigo='VIGENTE' AND c.fecha_firma IS NOT NULL AND c.fecha_firma<=hoy
 AND (c.fecha_inicio_vigencia IS NULL OR c.fecha_inicio_vigencia<=hoy) AND (c.fecha_fin_vigencia IS NULL OR c.fecha_fin_vigencia>=hoy)
 ORDER BY c.id_contrato DESC LIMIT 1;
 IF con.id_contrato IS NULL THEN RETURN jsonb_build_object('elegible',false,'motivo','CONTRATO_NO_FIRMADO_VIGENTE'); END IF;
 IF v.id_reserva IS NOT NULL THEN credito:=public.fn_sep_credito_venta_confirmado_v1(p_venta,v.id_reserva); END IF;
 IF credito IS NULL OR credito<0 THEN RETURN jsonb_build_object('elegible',false,'motivo','RESERVA_NO_CONCILIADA'); END IF;
 IF modalidad='CONTADO' THEN
   requerido:=v.precio_venta;
   -- El pago al contado se registra en el libro financiero, aunque no tenga aplicación a cuota.
   SELECT coalesce(sum(pg.monto),0) INTO cobrado
   FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago)
   WHERE pg.id_venta=p_venta AND pg.id_reserva IS NULL AND pg.id_moneda=v.id_moneda AND ep.codigo='CONFIRMADO' AND pg.fecha_confirmacion IS NOT NULL
     AND (SELECT coalesce(sum(f.monto),0) FROM public.fin_movimientos f JOIN public.fin_categorias cat USING(id_categoria)
          JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
          WHERE f.id_pago=pg.id_pago AND em.codigo='CONFIRMADO' AND cat.codigo='INGRESO_VENTA_LOTE')=pg.monto;
   cobrado:=cobrado+credito;
 ELSE
   SELECT pp.* INTO plan FROM public.pag_planes_pago pp WHERE pp.id_venta=p_venta AND pp.numero_version=1 ORDER BY pp.id_plan_pago LIMIT 1;
   IF plan.id_plan_pago IS NULL OR plan.id_moneda<>v.id_moneda OR plan.monto_venta<>v.precio_venta
      OR plan.monto_inicial<0 OR plan.monto_reserva_aplicada<0 OR credito<>plan.monto_reserva_aplicada THEN
     RETURN jsonb_build_object('elegible',false,'motivo','PLAN_ORIGINAL_O_RESERVA_INCONSISTENTE');
   END IF;
   requerido:=plan.monto_inicial+plan.monto_reserva_aplicada;
   -- Solo inicial aplicada al plan original, nunca cuotas ni amortizaciones.
   SELECT coalesce(sum(x.monto),0) INTO cobrado
   FROM (
    SELECT pg.id_pago,pg.monto monto_pago,sum(ap.monto_aplicado) monto
    FROM public.pag_pagos pg JOIN public.cfg_estados_pago ep USING(id_estado_pago)
    JOIN public.pag_aplicaciones_pago ap USING(id_pago) JOIN public.cfg_tipos_aplicacion_pago ta USING(id_tipo_aplicacion_pago)
    WHERE pg.id_venta=p_venta AND pg.id_moneda=v.id_moneda AND pg.id_plan_pago=plan.id_plan_pago AND ep.codigo='CONFIRMADO' AND pg.fecha_confirmacion IS NOT NULL
    AND ap.id_plan_pago=plan.id_plan_pago AND ap.activo AND ap.id_cuota IS NULL AND ta.codigo='INICIAL'
    AND (SELECT coalesce(sum(f.monto),0) FROM public.fin_movimientos f JOIN public.fin_categorias cat USING(id_categoria)
         JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero)
         WHERE f.id_pago=pg.id_pago AND em.codigo='CONFIRMADO' AND cat.codigo IN ('INGRESO_INICIAL_VENTA','INGRESO_SEPARACION_LOTE'))=pg.monto
    GROUP BY pg.id_pago,pg.monto HAVING sum(ap.monto_aplicado)<=pg.monto
   ) x;
   cobrado:=cobrado+credito;
 END IF;
 RETURN jsonb_build_object('elegible',cobrado=requerido,'motivo',CASE WHEN cobrado=requerido THEN 'ELEGIBLE' WHEN cobrado<requerido THEN 'IMPORTE_REQUERIDO_NO_CONCILIADO' ELSE 'IMPORTE_CONCILIADO_INCONSISTENTE' END,
 'idVenta',p_venta,'codigoVenta',v.codigo,'modalidad',modalidad,'precio',v.precio_venta,'idMoneda',v.id_moneda,
 'idContrato',con.id_contrato,'fechaFirma',con.fecha_firma,'idPlanOriginal',plan.id_plan_pago,'requerido',requerido,'conciliado',cobrado,'reserva',credito);
END $$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.previsualizar(p_venta bigint,p_historico boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE resultado jsonb; politica sgi_asesores_privado.politicas%ROWTYPE; laboral sgi_asesores_privado.condiciones_laborales%ROWTYPE; externa sgi_asesores_privado.condiciones_externas%ROWTYPE; fila record;
 referencia date; total_part numeric; cantidad integer; principales integer; tasa numeric; valor numeric; items jsonb:='[]'::jsonb; origen_regla text;
BEGIN
 resultado:=sgi_asesores_privado.elegibilidad(p_venta);
 IF NOT coalesce((resultado->>'elegible')::boolean,false) THEN RETURN resultado; END IF;
 referencia:=CASE WHEN p_historico THEN (now() AT TIME ZONE 'America/Lima')::date ELSE (resultado->>'fechaFirma')::date END;
 resultado:=resultado||jsonb_build_object('fechaReferenciaPolitica',referencia,'politicaReferencia',CASE WHEN p_historico THEN 'REGULARIZACION_ACTUAL' ELSE 'FECHA_FIRMA' END);
 SELECT count(*),coalesce(sum(porcentaje_participacion),0),count(*) FILTER(WHERE es_principal) INTO cantidad,total_part,principales FROM public.com_ventas_asesores WHERE id_venta=p_venta;
 IF cantidad=0 OR total_part<>100 OR principales<>1 OR EXISTS(SELECT 1 FROM public.com_ventas_asesores WHERE id_venta=p_venta AND (porcentaje_participacion IS NULL OR porcentaje_participacion<=0)) THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','ATRIBUCION_COMERCIAL_INCOMPLETA'); END IF;
 FOR fila IN SELECT va.id_venta_asesor,va.id_asesor,va.porcentaje_participacion,a.id_tipo_asesor,t.codigo tipo,a.fecha_inicio,a.fecha_fin,ea.permite_operar,
 concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre FROM public.com_ventas_asesores va
 JOIN public.com_asesores a USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) JOIN public.cfg_estados_asesor ea USING(id_estado_asesor) JOIN public.core_personas p USING(id_persona)
 WHERE va.id_venta=p_venta ORDER BY va.id_venta_asesor
 LOOP
   tasa:=NULL;origen_regla:=NULL;
   IF fila.tipo='INTERNO' THEN
     SELECT * INTO laboral FROM sgi_asesores_privado.condiciones_laborales WHERE id_asesor=fila.id_asesor AND desde<=referencia ORDER BY desde DESC LIMIT 1;
     IF laboral.id_condicion IS NULL THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','CONDICION_LABORAL_NO_CONFIGURADA','asesor',fila.nombre); END IF;
     IF laboral.esquema='SUELDO_FIJO' THEN tasa:=0; origen_regla:='SUELDO_FIJO';
     ELSIF laboral.esquema='PERSONALIZADA' THEN
       tasa:=CASE WHEN resultado->>'modalidad'='CONTADO' THEN laboral.tasa_contado ELSE laboral.tasa_financiada END; origen_regla:='LABORAL_PERSONALIZADA';
     ELSE
       SELECT * INTO politica FROM sgi_asesores_privado.politicas WHERE desde IS NOT NULL AND desde<=referencia ORDER BY desde DESC LIMIT 1;
       IF politica.id_politica IS NULL THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','POLITICA_SIN_VIGENCIA'); END IF;
       tasa:=CASE WHEN resultado->>'modalidad'='CONTADO' THEN politica.tasa_contado ELSE politica.tasa_financiada END; origen_regla:='POLITICA_GENERAL';
     END IF;
   ELSIF fila.tipo='EXTERNO' AND fila.permite_operar AND EXISTS(SELECT 1 FROM sgi_asesores_privado.altas_externas WHERE id_asesor=fila.id_asesor) THEN
     SELECT * INTO externa FROM sgi_asesores_privado.condiciones_externas WHERE id_asesor=fila.id_asesor AND desde<=referencia ORDER BY desde DESC LIMIT 1;
     tasa:=CASE WHEN resultado->>'modalidad'='CONTADO' THEN externa.tasa_contado ELSE externa.tasa_financiada END; origen_regla:='TASA_EXTERNA';
   END IF;
   IF tasa IS NULL THEN RETURN resultado||jsonb_build_object('elegible',false,'motivo','ASESOR_O_TASA_NO_HABILITADA','asesor',fila.nombre); END IF;
   valor:=round((resultado->>'precio')::numeric*tasa*fila.porcentaje_participacion/10000,2);
   items:=items||jsonb_build_array(jsonb_build_object('idVentaAsesor',fila.id_venta_asesor,'idAsesor',fila.id_asesor,'asesor',fila.nombre,'idTipoAsesor',fila.id_tipo_asesor,'tipo',fila.tipo,
     'participacion',fila.porcentaje_participacion,'tasa',tasa,'monto',valor,'origenRegla',origen_regla,
     'idPolitica',CASE WHEN origen_regla='POLITICA_GENERAL' THEN politica.id_politica END,
     'idCondicionLaboral',CASE WHEN fila.tipo='INTERNO' THEN laboral.id_condicion END,
     'idCondicionExterna',CASE WHEN fila.tipo='EXTERNO' THEN externa.id_condicion END));
 END LOOP;
 RETURN resultado||jsonb_build_object('items',items,'totalComision',(SELECT coalesce(sum((i->>'monto')::numeric),0) FROM jsonb_array_elements(items) i));
END $$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.generar(p_venta bigint,p_historico boolean,p_actor bigint DEFAULT NULL,p_motivo text DEFAULT NULL,p_huella text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE v public.ven_ventas%ROWTYPE; control sgi_asesores_privado.motor%ROWTYPE; prev sgi_asesores_privado.evaluaciones_venta%ROWTYPE; evaluacion jsonb; item jsonb; idregla bigint; idestado integer; idcalculo integer; cantidad integer:=0; origen text:=CASE WHEN p_historico THEN 'REGULARIZACION' ELSE 'AUTOMATICO' END;
BEGIN
 SELECT * INTO control FROM sgi_asesores_privado.motor WHERE unico;
 IF NOT p_historico AND NOT control.habilitado THEN RETURN jsonb_build_object('estado','MOTOR_DESHABILITADO'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('asesores:venta:'||p_venta::text,0));
 SELECT * INTO v FROM public.ven_ventas WHERE id_venta=p_venta FOR UPDATE;
 IF NOT FOUND THEN RETURN jsonb_build_object('estado','VENTA_INEXISTENTE'); END IF;
 IF NOT p_historico AND v.fecha_creacion<control.corte THEN RETURN jsonb_build_object('estado','HISTORICA'); END IF;
 IF p_historico AND control.habilitado AND v.fecha_creacion>=control.corte THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La venta pertenece al motor automático.'; END IF;
 SELECT * INTO prev FROM sgi_asesores_privado.evaluaciones_venta WHERE id_venta=p_venta;
 IF prev.estado IN ('GENERADA','SIN_COMISION') THEN RETURN prev.detalle||jsonb_build_object('estado',prev.estado,'repetido',true); END IF;
 PERFORM 1 FROM public.com_ventas_asesores WHERE id_venta=p_venta ORDER BY id_venta_asesor FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE va.id_venta=p_venta) THEN
   RETURN jsonb_build_object('estado','INCIDENCIA','motivo','COMISION_PREEXISTENTE_REQUIERE_REVISION');
 END IF;
 evaluacion:=sgi_asesores_privado.previsualizar(p_venta,p_historico);
 IF p_historico AND p_huella IS DISTINCT FROM encode(sha256(convert_to(evaluacion::text,'UTF8')),'hex') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La evaluación cambió; actualice la vista y confirme nuevamente.'; END IF;
 IF NOT coalesce((evaluacion->>'elegible')::boolean,false) THEN
   IF p_historico THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Venta no elegible: %',evaluacion->>'motivo'; END IF;
   INSERT INTO sgi_asesores_privado.evaluaciones_venta(id_venta,estado,detalle,origen) VALUES(p_venta,'PENDIENTE',evaluacion,origen)
   ON CONFLICT(id_venta) DO UPDATE SET estado=excluded.estado,detalle=excluded.detalle,evaluada_en=now();
   RETURN evaluacion||jsonb_build_object('estado','PENDIENTE');
 END IF;
 SELECT id_estado_comision INTO STRICT idestado FROM public.cfg_estados_comision WHERE codigo='PENDIENTE' AND activo;
 SELECT id_tipo_calculo_comision INTO STRICT idcalculo FROM public.cfg_tipos_calculo_comision WHERE codigo='PORCENTAJE' AND activo;
 FOR item IN SELECT value FROM jsonb_array_elements(evaluacion->'items') LOOP
   IF (item->>'tasa')::numeric=0 OR (item->>'monto')::numeric=0 THEN CONTINUE; END IF;
   -- Registro técnico congelado, inactivo para el selector heredado: conserva la FK histórica.
   INSERT INTO public.com_reglas_comision(id_tipo_asesor,id_modalidad_venta,id_tipo_calculo_comision,id_moneda,codigo,nombre,valor,fecha_desde,activo)
   VALUES((item->>'idTipoAsesor')::integer,v.id_modalidad_venta,idcalculo,v.id_moneda,'CMS2-R-'||(item->>'idVentaAsesor'),'Regla aplicada motor v2',(item->>'tasa')::numeric,now(),false) RETURNING id_regla_comision INTO idregla;
   INSERT INTO public.com_comisiones(id_venta_asesor,id_regla_comision,id_estado_comision,id_moneda,codigo,monto_base,valor_regla_aplicado,porcentaje_participacion_aplicado,monto_comision_calculada,monto_comision_final,fecha_generacion,fecha_elegibilidad,snapshot_motor,observaciones)
   VALUES((item->>'idVentaAsesor')::bigint,idregla,idestado,v.id_moneda,'CMS2-'||(item->>'idVentaAsesor'),v.precio_venta,(item->>'tasa')::numeric,(item->>'participacion')::numeric,(item->>'monto')::numeric,(item->>'monto')::numeric,now(),now(),
     (evaluacion-'items')||item||jsonb_build_object('origen',origen,'actorRegularizacion',p_actor,'motivoRegularizacion',p_motivo),left(p_motivo,500));
   cantidad:=cantidad+1;
 END LOOP;
 INSERT INTO sgi_asesores_privado.evaluaciones_venta(id_venta,estado,detalle,origen,actor,motivo)
 VALUES(p_venta,CASE WHEN cantidad=0 THEN 'SIN_COMISION' ELSE 'GENERADA' END,evaluacion,origen,p_actor,p_motivo)
 ON CONFLICT(id_venta) DO UPDATE SET estado=excluded.estado,detalle=excluded.detalle,origen=excluded.origen,actor=excluded.actor,motivo=excluded.motivo,evaluada_en=now();
 RETURN evaluacion||jsonb_build_object('estado',CASE WHEN cantidad=0 THEN 'SIN_COMISION' ELSE 'GENERADA' END,'cantidad',cantidad);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_motor_configurar_v1(p_actor bigint,p_habilitar boolean,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE control sgi_asesores_privado.motor%ROWTYPE; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF p_habilitar IS NULL OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento requerido.'; END IF;
 SELECT * INTO control FROM sgi_asesores_privado.motor WHERE unico FOR UPDATE;
 IF control.habilitado=p_habilitar THEN RETURN to_jsonb(control); END IF;
 IF p_habilitar AND (NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas WHERE desde<=hoy)
   OR EXISTS(SELECT 1 FROM public.sp_listar_asesores() a JOIN public.com_asesores ca USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
       WHERE t.codigo='INTERNO' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=a.id_asesor AND l.desde<=hoy)))
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Configure política vigente y condiciones de todos los asesores internos operativos.'; END IF;
 UPDATE sgi_asesores_privado.motor SET habilitado=p_habilitar,corte=CASE WHEN p_habilitar THEN clock_timestamp() ELSE corte END,actualizado_por=p_actor,actualizado_en=now(),motivo=trim(p_motivo) WHERE unico RETURNING * INTO control;
 INSERT INTO sgi_asesores_privado.motor_eventos(habilitado,corte,actor,motivo) VALUES(control.habilitado,control.corte,p_actor,control.motivo);
 RETURN to_jsonb(control);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_regularizar_v1(p_actor bigint,p_venta bigint,p_motivo text,p_sin_pago_previo boolean,p_huella text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF p_huella IS NULL OR p_huella !~ '^[a-f0-9]{64}$' OR NOT coalesce(p_sin_pago_previo,false) OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Confirme revisión del pago histórico y sustente la regularización.'; END IF;
 IF EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN public.com_asesores a USING(id_asesor) JOIN public.seg_usuarios u USING(id_persona) WHERE va.id_venta=p_venta AND u.id_usuario=p_actor) THEN RAISE EXCEPTION 'ASESOR_DENEGADO|No regularice sus propias comisiones.'; END IF;
 RETURN sgi_asesores_privado.generar(p_venta,true,p_actor,trim(p_motivo),p_huella);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_revision_motor_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE control sgi_asesores_privado.motor%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 SELECT * INTO control FROM sgi_asesores_privado.motor WHERE unico;
 RETURN jsonb_build_object('motor',to_jsonb(control),'ventas',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."idVenta" DESC) FROM (
 SELECT v.id_venta "idVenta",v.codigo,v.precio_venta precio,m.codigo modalidad,trim(mon.codigo) moneda,
 (control.corte IS NULL OR v.fecha_creacion<control.corte) historica,
 e.estado "estadoEvaluacion",
 CASE WHEN e.estado IN ('GENERADA','SIN_COMISION') THEN e.detalle ELSE sgi_asesores_privado.previsualizar(v.id_venta,NOT control.habilitado OR v.fecha_creacion<control.corte) END evaluacion,
 encode(sha256(convert_to(sgi_asesores_privado.previsualizar(v.id_venta,NOT control.habilitado OR v.fecha_creacion<control.corte)::text,'UTF8')),'hex') huella,
 EXISTS(SELECT 1 FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE va.id_venta=v.id_venta) "conComision"
 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev USING(id_estado_venta) JOIN public.cfg_modalidades_venta m USING(id_modalidad_venta) JOIN public.cfg_monedas mon USING(id_moneda)
 LEFT JOIN sgi_asesores_privado.evaluaciones_venta e USING(id_venta)
 WHERE ev.codigo='CONTRATADA' ORDER BY v.id_venta DESC LIMIT 100) x),'[]'::jsonb));
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_comisiones_listar_v2(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.view');
 RETURN coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id_comision DESC) FROM (
 SELECT c.id_comision,c.codigo codigo_comision,v.codigo codigo_venta,l.codigo lote_codigo,concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) asesor_nombre,
 mo.nombre modalidad,c.monto_base precio_venta,c.valor_regla_aplicado porcentaje_comision,c.monto_comision_final monto_comision,
 ec.nombre estado_comision,con.codigo contrato_codigo,con.estado contrato_estado,c.fecha_generacion,c.fecha_aprobacion,
 c.porcentaje_participacion_aplicado participacion,trim(mon.codigo) moneda,c.snapshot_motor->>'origen' origen,c.snapshot_motor->>'origenRegla' origen_regla,
 sgi_asesores_privado.nombre_actor(c.id_usuario_aprobacion) aprobado_por
 FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.com_asesores a USING(id_asesor)
 JOIN public.core_personas per USING(id_persona) JOIN public.ven_ventas v USING(id_venta) JOIN public.inm_lotes l USING(id_lote)
 JOIN public.cfg_modalidades_venta mo USING(id_modalidad_venta) JOIN public.cfg_estados_comision ec USING(id_estado_comision) JOIN public.cfg_monedas mon ON mon.id_moneda=c.id_moneda
 LEFT JOIN LATERAL(SELECT ct.codigo,es.nombre estado FROM public.ven_contratos ct JOIN public.cfg_estados_contrato es USING(id_estado_contrato) WHERE ct.id_venta=v.id_venta ORDER BY (es.codigo='VIGENTE') DESC,ct.id_contrato DESC LIMIT 1) con ON true
 WHERE c.snapshot_motor IS NOT NULL OR EXISTS(SELECT 1 FROM public.rrhh_trabajadores tr JOIN public.seg_usuarios u USING(id_persona) JOIN public.seg_usuarios_roles ur USING(id_usuario) JOIN public.seg_roles r USING(id_rol) WHERE tr.id_persona=a.id_persona AND r.codigo='ASESOR')
 ) x),'[]'::jsonb);
END $$;
CREATE OR REPLACE FUNCTION public.sp_aprobar_devengo_comision(p_id_comision bigint,p_id_usuario bigint DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE c public.com_comisiones%ROWTYPE; venta bigint; asesor bigint; e jsonb; pendiente integer; aprobado integer;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_id_usuario,'advisors.approve');
 PERFORM sgi_asesores_privado.exigir(p_id_usuario,'advisors.commercial_configure');
 SELECT va.id_venta,va.id_asesor INTO venta,asesor FROM public.com_comisiones co JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE co.id_comision=p_id_comision;
 IF venta IS NULL THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Comisión inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_id_usuario,'advisors.approve',asesor);
 PERFORM pg_advisory_xact_lock(hashtextextended('asesores:venta:'||venta::text,0));
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=venta FOR UPDATE;
 SELECT * INTO c FROM public.com_comisiones WHERE id_comision=p_id_comision FOR UPDATE;
 SELECT id_estado_comision INTO STRICT pendiente FROM public.cfg_estados_comision WHERE codigo='PENDIENTE';
 SELECT id_estado_comision INTO STRICT aprobado FROM public.cfg_estados_comision WHERE codigo='APROBADA';
 IF c.id_estado_comision<>pendiente OR c.snapshot_motor IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión no pendiente o heredada sin regularización.'; END IF;
 e:=sgi_asesores_privado.elegibilidad(venta);
 IF NOT coalesce((e->>'elegible')::boolean,false) OR (e->>'precio')::numeric<>c.monto_base OR (e->>'idContrato')::bigint IS DISTINCT FROM (c.snapshot_motor->>'idContrato')::bigint
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La elegibilidad cambió; revisar comisión.'; END IF;
 UPDATE public.com_comisiones SET id_estado_comision=aprobado,fecha_aprobacion=now(),id_usuario_aprobacion=p_id_usuario,fecha_actualizacion=now() WHERE id_comision=p_id_comision;
 RETURN jsonb_build_object('success',true,'estado','APROBADA','id_comision',p_id_comision,'mensaje','Comisión aprobada; pendiente de liquidación quincenal.');
END $$;
CREATE OR REPLACE FUNCTION public.sp_calcular_comision_venta(p_id_venta bigint,p_id_asesor bigint DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO 'pg_catalog','pg_temp' AS $$
BEGIN RAISE EXCEPTION 'ASESOR_CONFLICTO|Motor heredado deshabilitado. Use elegibilidad y regularización autorizada.'; END $$;
REVOKE ALL ON FUNCTION public.sp_calcular_comision_venta(bigint,bigint) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
-- Protege atribuciones ya congeladas, incluida una evaluación con tasa cero.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.proteger_atribucion() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE venta bigint;
BEGIN
 venta:=CASE WHEN TG_OP='DELETE' THEN OLD.id_venta ELSE NEW.id_venta END;
 PERFORM pg_advisory_xact_lock(hashtextextended('asesores:venta:'||venta::text,0));
 IF TG_OP='UPDATE' AND ROW(OLD.id_venta,OLD.id_asesor,OLD.porcentaje_participacion,OLD.es_principal) IS NOT DISTINCT FROM ROW(NEW.id_venta,NEW.id_asesor,NEW.porcentaje_participacion,NEW.es_principal) THEN RETURN NEW; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.evaluaciones_venta WHERE id_venta=venta AND estado IN ('GENERADA','SIN_COMISION'))
 OR (TG_OP='UPDATE' AND EXISTS(SELECT 1 FROM sgi_asesores_privado.evaluaciones_venta WHERE id_venta=OLD.id_venta AND estado IN ('GENERADA','SIN_COMISION'))) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Atribución económica congelada; requiere regularización.'; END IF;
 IF TG_OP='DELETE' THEN RETURN OLD; END IF; RETURN NEW;
END $$;
CREATE TRIGGER trg_asesores_proteger_atribucion BEFORE INSERT OR UPDATE OR DELETE ON public.com_ventas_asesores FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.proteger_atribucion();
CREATE OR REPLACE FUNCTION sgi_asesores_privado.evento_venta() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE venta bigint; reserva bigint; pago bigint; candidato bigint;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.motor WHERE unico AND habilitado) THEN RETURN NEW; END IF;
 IF TG_TABLE_NAME IN ('ven_ventas','ven_contratos','com_ventas_asesores') THEN venta:=NEW.id_venta;
 ELSIF TG_TABLE_NAME='pag_pagos' THEN venta:=NEW.id_venta;reserva:=NEW.id_reserva;
 ELSE pago:=NEW.id_pago; SELECT id_venta,id_reserva INTO venta,reserva FROM public.pag_pagos WHERE id_pago=pago; END IF;
 FOR candidato IN SELECT id_venta FROM public.ven_ventas WHERE id_venta=venta OR (reserva IS NOT NULL AND id_reserva=reserva) ORDER BY id_venta LOOP
  BEGIN
   PERFORM sgi_asesores_privado.generar(candidato,false);
  EXCEPTION WHEN OTHERS THEN
   -- La comisión no debe interrumpir la firma ni la conciliación. La incidencia queda trazada.
   INSERT INTO sgi_asesores_privado.evaluaciones_venta(id_venta,estado,detalle,origen)
    SELECT candidato,'INCIDENCIA',jsonb_build_object('motivo','ERROR_MOTOR','sqlstate',SQLSTATE),'AUTOMATICO'
    WHERE EXISTS(SELECT 1 FROM public.ven_ventas v JOIN sgi_asesores_privado.motor m ON m.unico WHERE v.id_venta=candidato AND m.habilitado AND v.fecha_creacion>=m.corte)
    ON CONFLICT(id_venta) DO UPDATE SET estado='INCIDENCIA',detalle=excluded.detalle,evaluada_en=now()
    WHERE sgi_asesores_privado.evaluaciones_venta.estado NOT IN ('GENERADA','SIN_COMISION');
  END;
 END LOOP;
 RETURN NEW;
END $$;
CREATE CONSTRAINT TRIGGER trg_asesores_venta AFTER INSERT OR UPDATE ON public.ven_ventas DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_venta();
CREATE CONSTRAINT TRIGGER trg_asesores_contrato AFTER INSERT OR UPDATE ON public.ven_contratos DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_venta();
CREATE CONSTRAINT TRIGGER trg_asesores_pago AFTER INSERT OR UPDATE ON public.pag_pagos DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_venta();
CREATE CONSTRAINT TRIGGER trg_asesores_aplicacion AFTER INSERT OR UPDATE ON public.pag_aplicaciones_pago DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_venta();
CREATE CONSTRAINT TRIGGER trg_asesores_movimiento AFTER INSERT OR UPDATE ON public.fin_movimientos DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_venta();
CREATE CONSTRAINT TRIGGER trg_asesores_atribucion AFTER INSERT OR UPDATE ON public.com_ventas_asesores DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.evento_venta();
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_asesores_privado FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_asesores_motor_configurar_v1(bigint,boolean,text),public.sp_asesores_regularizar_v1(bigint,bigint,text,boolean,text),public.sp_asesores_revision_motor_v1(bigint),public.sp_asesores_comisiones_listar_v2(bigint),public.sp_aprobar_devengo_comision(bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_motor_configurar_v1(bigint,boolean,text),public.sp_asesores_regularizar_v1(bigint,bigint,text,boolean,text),public.sp_asesores_revision_motor_v1(bigint),public.sp_asesores_comisiones_listar_v2(bigint),public.sp_aprobar_devengo_comision(bigint,bigint) TO sigi_app_user,sgi_backend_user,service_role;
