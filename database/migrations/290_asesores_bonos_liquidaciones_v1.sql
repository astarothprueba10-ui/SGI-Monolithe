-- Bloque 5: liquidación interna, sin desembolsos ni planilla legal.
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR','ASESOR_ACTIVAR','ASESOR_RECUPERAR','ASESOR_JORNADA','ASESOR_ASISTENCIA','ASESOR_JUSTIFICAR','ASESOR_BONO','ASESOR_LIQ_REVISAR','ASESOR_LIQ_APROBAR','ASESOR_LIQ_ANULAR','ASESOR_BONO_ANULAR'));
CREATE TABLE sgi_asesores_privado.bonos (
 id_bono bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 periodo date NOT NULL CHECK(extract(day from periodo) IN (1,16)),
 tipo text NOT NULL CHECK(tipo IN ('FIJO','EXTRAORDINARIO','META_VENTAS','META_IMPORTE')),
 nombre text NOT NULL CHECK(length(trim(nombre)) BETWEEN 3 AND 120),
 id_moneda integer NOT NULL REFERENCES public.cfg_monedas(id_moneda),
 monto numeric(14,2) NOT NULL CHECK(monto>0),
 meta numeric(14,2),
 motivo text NOT NULL CHECK(length(trim(motivo)) BETWEEN 10 AND 500),
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 anulado_en timestamptz, anulado_por bigint REFERENCES public.seg_usuarios(id_usuario), motivo_anulacion text,
 CHECK((tipo IN ('FIJO','EXTRAORDINARIO') AND meta IS NULL) OR (tipo='META_VENTAS' AND meta>0 AND trunc(meta)=meta) OR (tipo='META_IMPORTE' AND meta>0)),
 CHECK((anulado_en IS NULL AND anulado_por IS NULL AND motivo_anulacion IS NULL) OR (anulado_en IS NOT NULL AND anulado_por IS NOT NULL AND motivo_anulacion IS NOT NULL))
);
CREATE UNIQUE INDEX bonos_nombre_activo ON sgi_asesores_privado.bonos(id_asesor,periodo,lower(trim(nombre))) WHERE anulado_en IS NULL;
CREATE TABLE sgi_asesores_privado.liquidaciones (
 id_liquidacion bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_asesor bigint NOT NULL REFERENCES public.com_asesores(id_asesor),
 periodo date NOT NULL CHECK(extract(day from periodo) IN (1,16)),
 hasta date NOT NULL,
 id_moneda integer NOT NULL REFERENCES public.cfg_monedas(id_moneda),
 estado text NOT NULL CHECK(estado IN ('REVISADA','APROBADA','OBSERVADA','ANULADA')),
 snapshot jsonb NOT NULL,
 total numeric(14,2) NOT NULL CHECK(total>=0),
 huella text NOT NULL,
 revisado_por bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 revisado_en timestamptz NOT NULL DEFAULT now(),
 aprobado_por bigint REFERENCES public.seg_usuarios(id_usuario),
 aprobado_en timestamptz,
 motivo text NOT NULL,
 CHECK(hasta>=periodo),
 CHECK((aprobado_por IS NULL)=(aprobado_en IS NULL))
);
CREATE UNIQUE INDEX liquidacion_periodo_activa ON sgi_asesores_privado.liquidaciones(id_asesor,periodo) WHERE estado<>'ANULADA';
CREATE TABLE sgi_asesores_privado.liquidacion_conceptos (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_liquidacion bigint NOT NULL REFERENCES sgi_asesores_privado.liquidaciones(id_liquidacion),
 tipo text NOT NULL CHECK(tipo IN ('SUELDO','COMISION','BONO','DESCUENTO')),
 origen bigint NOT NULL,
 importe numeric(14,2) NOT NULL,
 detalle jsonb NOT NULL,
 activo boolean NOT NULL DEFAULT true,
 UNIQUE(id_liquidacion,tipo,origen)
);
CREATE UNIQUE INDEX liquidacion_origen_activo ON sgi_asesores_privado.liquidacion_conceptos(tipo,origen) WHERE activo AND tipo<>'SUELDO';
CREATE TABLE sgi_asesores_privado.liquidacion_eventos (
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 id_liquidacion bigint NOT NULL REFERENCES sgi_asesores_privado.liquidaciones(id_liquidacion),
 evento text NOT NULL,
 motivo text NOT NULL,
 actor bigint REFERENCES public.seg_usuarios(id_usuario),
 fecha timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE sgi_asesores_privado.bonos ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.liquidaciones ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.liquidacion_conceptos ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.liquidacion_eventos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.bonos,sgi_asesores_privado.liquidaciones,sgi_asesores_privado.liquidacion_conceptos,sgi_asesores_privado.liquidacion_eventos FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.fin_quincena(d date) RETURNS date LANGUAGE sql IMMUTABLE SET search_path TO 'pg_catalog' AS $$
 SELECT CASE WHEN extract(day from d)=1 THEN d+14 ELSE (date_trunc('month',d)+interval '1 month - 1 day')::date END
$$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.periodo_valido(d date) RETURNS void LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog' AS $$
BEGIN IF d IS NULL OR extract(day from d) NOT IN (1,16) OR d> (now() AT TIME ZONE 'America/Lima')::date THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Seleccione una quincena iniciada.'; END IF; END $$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.bono_resultado(b sgi_asesores_privado.bonos) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE evidencia jsonb:='[]'; valor numeric:=0; cumple boolean;
BEGIN
 IF b.tipo IN ('META_VENTAS','META_IMPORTE') THEN
  SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]'::jsonb),coalesce(CASE WHEN b.tipo='META_VENTAS' THEN count(*) ELSE sum(x.importe) END,0) INTO evidencia,valor FROM (
   SELECT v.id_venta id,v.codigo,round(v.precio_venta*sum(va.porcentaje_participacion)/100,2) importe
   FROM public.com_ventas_asesores va JOIN public.ven_ventas v USING(id_venta)
   CROSS JOIN LATERAL (SELECT sgi_asesores_privado.elegibilidad(v.id_venta) e) e
   WHERE va.id_asesor=b.id_asesor AND va.porcentaje_participacion>0 AND v.id_moneda=b.id_moneda
   AND (SELECT coalesce(sum(z.porcentaje_participacion),0) FROM public.com_ventas_asesores z WHERE z.id_venta=v.id_venta)=100 AND (e.e->>'elegible')::boolean AND (e.e->>'fechaFirma')::date BETWEEN b.periodo AND sgi_asesores_privado.fin_quincena(b.periodo)
   GROUP BY v.id_venta,v.codigo,v.precio_venta) x;
 END IF;
 cumple:=b.anulado_en IS NULL AND (b.tipo IN ('FIJO','EXTRAORDINARIO') OR valor>=b.meta);
 RETURN jsonb_build_object('cumple',cumple,'avance',valor,'ventas',evidencia);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_bono_v1(p_actor bigint,p_asesor bigint,p_periodo date,p_tipo text,p_nombre text,p_moneda integer,p_monto numeric,p_meta numeric,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE b sgi_asesores_privado.bonos%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',p_asesor);
 PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM public.sp_listar_asesores() WHERE id_asesor=p_asesor) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor no operativo.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_asesor=p_asesor AND periodo=p_periodo AND estado<>'ANULADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Quincena con liquidación activa.'; END IF;
 IF p_tipo IS NULL OR p_tipo NOT IN ('FIJO','EXTRAORDINARIO','META_VENTAS','META_IMPORTE') OR p_nombre IS NULL OR length(trim(p_nombre)) NOT BETWEEN 3 AND 120 OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 OR p_monto IS NULL OR p_monto<=0 OR p_monto>=1e12 OR scale(p_monto)>2 OR NOT EXISTS(SELECT 1 FROM public.cfg_monedas WHERE id_moneda=p_moneda AND activo)
 OR (p_tipo IN ('FIJO','EXTRAORDINARIO') AND p_meta IS NOT NULL) OR (p_tipo IN ('META_VENTAS','META_IMPORTE') AND (p_meta IS NULL OR p_meta<=0 OR p_meta>=1e12 OR scale(p_meta)>2)) OR (p_tipo='META_VENTAS' AND trunc(p_meta)<>p_meta) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Bono, moneda o meta inválidos.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.bonos WHERE id_asesor=p_asesor AND periodo=p_periodo AND lower(trim(nombre))=lower(trim(p_nombre)) AND anulado_en IS NULL) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Bono repetido.'; END IF;
 INSERT INTO sgi_asesores_privado.bonos(id_asesor,periodo,tipo,nombre,id_moneda,monto,meta,motivo,actor) VALUES(p_asesor,p_periodo,p_tipo,trim(p_nombre),p_moneda,p_monto,p_meta,trim(p_motivo),p_actor) RETURNING * INTO b;
 RETURN to_jsonb(b)||sgi_asesores_privado.bono_resultado(b);
END $$;
-- Preview uses daily salary accrual, weighted by days in each half-month. No retroactive inference.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.preliquidar(p_asesor bigint,p_periodo date,p_excluir bigint DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE fin date; dias_periodo integer; tipo text; items jsonb:='[]'; incidencias jsonb:='[]'; monedas integer[]; bruto numeric; com numeric; bon numeric; des numeric; neto numeric; faltan integer; pendientes integer; omitidos integer; datos jsonb; b sgi_asesores_privado.bonos%ROWTYPE; res jsonb; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 fin:=sgi_asesores_privado.fin_quincena(p_periodo); dias_periodo:=fin-p_periodo+1;
 SELECT t.codigo INTO tipo FROM public.com_asesores a JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) WHERE a.id_asesor=p_asesor;
 IF tipo IS NULL OR tipo NOT IN ('INTERNO','EXTERNO') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor inválido.'; END IF;
 IF tipo='INTERNO' THEN
  WITH fechas AS (SELECT g::date d FROM generate_series(p_periodo::timestamp,fin::timestamp,interval '1 day') g),
  laborales AS (SELECT f.d,c.id_condicion,c.sueldo_mensual,c.id_moneda,t.id_trabajador FROM fechas f
  JOIN public.com_asesores a ON a.id_asesor=p_asesor
  LEFT JOIN LATERAL(SELECT w.id_trabajador FROM public.rrhh_trabajadores w WHERE w.id_persona=a.id_persona AND w.fecha_ingreso<=f.d AND (w.fecha_cese IS NULL OR w.fecha_cese>=f.d) ORDER BY w.fecha_ingreso DESC,w.id_trabajador DESC LIMIT 1)t ON true
  LEFT JOIN LATERAL(SELECT l.* FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=p_asesor AND l.id_trabajador=t.id_trabajador AND l.desde<=f.d ORDER BY l.desde DESC LIMIT 1)c ON true)
  SELECT count(*) FILTER(WHERE id_trabajador IS NOT NULL AND id_condicion IS NULL),
  coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','SUELDO','origen',x.id_condicion,'idMoneda',x.id_moneda,'importe',x.importe,'detalle',to_jsonb(x)) ORDER BY x.id_condicion) FROM (
   SELECT id_condicion,id_moneda,sueldo_mensual,min(d) desde,max(d) hasta,count(*) dias,round(sueldo_mensual*count(*)/(2*dias_periodo),2) importe FROM laborales WHERE id_condicion IS NOT NULL GROUP BY id_condicion,id_moneda,sueldo_mensual)x),'[]')
  INTO faltan,items FROM laborales;
  IF faltan>0 THEN incidencias:=incidencias||jsonb_build_array('FALTAN_CONDICIONES_LABORALES:'||faltan); END IF;
  SELECT count(*) INTO pendientes FROM sgi_asesores_privado.asistencias WHERE id_asesor=p_asesor AND fecha BETWEEN p_periodo AND fin AND estado='FALTA_PENDIENTE';
  IF pendientes>0 THEN incidencias:=incidencias||jsonb_build_array('FALTAS_POR_EVALUAR:'||pendientes); END IF;
 END IF;
 items:=items||coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','COMISION','origen',c.id_comision,'idMoneda',c.id_moneda,'importe',c.monto_comision_final,'detalle',jsonb_build_object('codigo',c.codigo,'venta',va.id_venta,'fechaAprobacion',c.fecha_aprobacion)) ORDER BY c.id_comision)
 FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.cfg_estados_comision e USING(id_estado_comision)
 WHERE va.id_asesor=p_asesor AND e.codigo='APROBADA' AND c.snapshot_motor IS NOT NULL AND c.fecha_pago IS NULL AND (c.fecha_aprobacion AT TIME ZONE 'America/Lima')::date<=fin
 AND sgi_asesores_privado.anulacion_bloqueante(va.id_venta) IS NULL AND (sgi_asesores_privado.elegibilidad(va.id_venta)->>'elegible')::boolean
 AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'confirmado')::numeric=0 AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'pendientes')::int=0 AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'inconsistentes')::int=0
 AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='COMISION' AND x.origen=c.id_comision AND x.activo AND x.id_liquidacion IS DISTINCT FROM p_excluir)),'[]');
 FOR b IN SELECT * FROM sgi_asesores_privado.bonos WHERE id_asesor=p_asesor AND periodo=p_periodo AND anulado_en IS NULL ORDER BY id_bono LOOP
  res:=sgi_asesores_privado.bono_resultado(b);
  IF (res->>'cumple')::boolean THEN items:=items||jsonb_build_array(jsonb_build_object('tipo','BONO','origen',b.id_bono,'idMoneda',b.id_moneda,'importe',b.monto,'detalle',jsonb_build_object('nombre',b.nombre,'tipo',b.tipo,'meta',b.meta)||res)); END IF;
 END LOOP;
 items:=items||coalesce((SELECT jsonb_agg(jsonb_build_object('tipo','DESCUENTO','origen',a.id_asistencia,'idMoneda',a.id_moneda,'importe',-a.descuento_propuesto,'detalle',jsonb_build_object('fecha',a.fecha,'version',a.version,'sueldo',a.sueldo_base,'divisor',a.divisor_dias)) ORDER BY a.id_asistencia) FROM sgi_asesores_privado.asistencias a WHERE a.id_asesor=p_asesor AND a.fecha BETWEEN p_periodo AND fin AND a.estado='INJUSTIFICADA' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='DESCUENTO' AND x.origen=a.id_asistencia AND x.activo AND x.id_liquidacion IS DISTINCT FROM p_excluir)),'[]');
 SELECT array_agg(DISTINCT (x->>'idMoneda')::integer),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='SUELDO'),0),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='COMISION'),0),coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='BONO'),0),-coalesce(sum((x->>'importe')::numeric) FILTER(WHERE x->>'tipo'='DESCUENTO'),0),coalesce(sum((x->>'importe')::numeric),0)
 INTO monedas,bruto,com,bon,des,neto FROM jsonb_array_elements(items)x;
 IF coalesce(cardinality(monedas),0)<>1 THEN incidencias:=incidencias||jsonb_build_array(CASE WHEN monedas IS NULL THEN 'SIN_CONCEPTOS' ELSE 'MONEDAS_DISTINTAS' END); END IF;
 IF neto<0 OR des>bruto THEN incidencias:=incidencias||jsonb_build_array('DESCUENTO_SUPERA_SUELDO'); END IF;
 IF fin>=hoy THEN incidencias:=incidencias||jsonb_build_array('QUINCENA_NO_CERRADA'); END IF;
 datos:=jsonb_build_object('idAsesor',p_asesor,'periodo',p_periodo,'hasta',fin,'idMoneda',CASE WHEN cardinality(monedas)=1 THEN monedas[1] END,'items',items,'sueldo',bruto,'comisiones',com,'bonos',bon,'descuentos',des,'total',neto,'incidencias',incidencias,'criterio','MITAD_MENSUAL_PRORRATEADA_POR_DIAS_CALENDARIO');
 RETURN datos||jsonb_build_object('huella',encode(sha256(convert_to(datos::text,'UTF8')),'hex'),'listo',jsonb_array_length(incidencias)=0);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_preliquidar_v1(p_actor bigint,p_asesor bigint,p_periodo date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure'); RETURN sgi_asesores_privado.preliquidar(p_asesor,p_periodo); END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_liquidacion_revisar_v1(p_actor bigint,p_asesor bigint,p_periodo date,p_huella text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE datos jsonb; l bigint; x jsonb;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure',p_asesor);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=p_asesor FOR UPDATE;
 IF p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento obligatorio.'; END IF;
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_asesor=p_asesor AND periodo=p_periodo AND estado<>'ANULADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación activa.'; END IF;
 datos:=sgi_asesores_privado.preliquidar(p_asesor,p_periodo);
 IF NOT (datos->>'listo')::boolean OR p_huella IS DISTINCT FROM datos->>'huella' THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Preliquidación cambió o tiene incidencias.'; END IF;
 INSERT INTO sgi_asesores_privado.liquidaciones(id_asesor,periodo,hasta,id_moneda,estado,snapshot,total,huella,revisado_por,motivo)
 VALUES(p_asesor,p_periodo,(datos->>'hasta')::date,(datos->>'idMoneda')::int,'REVISADA',datos,(datos->>'total')::numeric,p_huella,p_actor,trim(p_motivo)) RETURNING id_liquidacion INTO l;
 FOR x IN SELECT value FROM jsonb_array_elements(datos->'items') LOOP
  INSERT INTO sgi_asesores_privado.liquidacion_conceptos(id_liquidacion,tipo,origen,importe,detalle) VALUES(l,x->>'tipo',(x->>'origen')::bigint,(x->>'importe')::numeric,x->'detalle');
 END LOOP;
 INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo,actor) VALUES(l,'REVISADA',trim(p_motivo),p_actor);
 RETURN jsonb_build_object('id',l,'estado','REVISADA');
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_liquidacion_decidir_v1(p_actor bigint,p_id bigint,p_accion text,p_huella text,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE l sgi_asesores_privado.liquidaciones%ROWTYPE; datos jsonb; nuevo text;
BEGIN
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Liquidación inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',l.id_asesor);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=l.id_asesor FOR UPDATE;
 SELECT * INTO l FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=p_id FOR UPDATE;
 IF p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 OR p_huella IS DISTINCT FROM l.huella OR p_accion IS NULL OR p_accion NOT IN ('APROBAR','ANULAR') THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Decisión o sustento inválido.'; END IF;
 IF p_accion='APROBAR' THEN
  IF l.estado<>'REVISADA' OR l.revisado_por=p_actor THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Revisión y aprobación requieren responsables distintos.'; END IF;
  datos:=sgi_asesores_privado.preliquidar(l.id_asesor,l.periodo,l.id_liquidacion);
  IF NOT (datos->>'listo')::boolean OR datos->>'huella' IS DISTINCT FROM l.huella THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Conceptos cambiaron. Anule y vuelva a revisar.'; END IF;
  UPDATE sgi_asesores_privado.liquidaciones SET estado='APROBADA',aprobado_por=p_actor,aprobado_en=now() WHERE id_liquidacion=p_id; nuevo:='APROBADA';
 ELSE
  IF l.estado NOT IN ('REVISADA','APROBADA','OBSERVADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Liquidación no anulable.'; END IF;
  UPDATE sgi_asesores_privado.liquidaciones SET estado='ANULADA' WHERE id_liquidacion=p_id;
  UPDATE sgi_asesores_privado.liquidacion_conceptos SET activo=false WHERE id_liquidacion=p_id; nuevo:='ANULADA';
 END IF;
 INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo,actor) VALUES(p_id,nuevo,trim(p_motivo),p_actor);
 RETURN jsonb_build_object('id',p_id,'estado',nuevo);
END $$;
-- Source changes invalidate reviewed/approved snapshots. No automatic replacement or money movements.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.observar_liquidacion(p_asesor bigint,p_fecha date,p_comision bigint,p_motivo text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE l bigint;
BEGIN
 FOR l IN UPDATE sgi_asesores_privado.liquidaciones q SET estado='OBSERVADA' WHERE q.estado IN ('REVISADA','APROBADA') AND (
 (p_asesor IS NOT NULL AND q.id_asesor=p_asesor AND (p_fecha IS NULL OR p_fecha BETWEEN q.periodo AND q.hasta)) OR
 (p_comision IS NOT NULL AND EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.id_liquidacion=q.id_liquidacion AND x.tipo='COMISION' AND x.origen=p_comision AND x.activo))) RETURNING q.id_liquidacion
 LOOP INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo) VALUES(l,'OBSERVADA',p_motivo); END LOOP;
END $$;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE a bigint;
BEGIN
 IF TG_TABLE_NAME='asistencias' THEN PERFORM sgi_asesores_privado.observar_liquidacion(NEW.id_asesor,NEW.fecha,NULL,'Cambio de asistencia');
 ELSIF TG_TABLE_NAME='condiciones_laborales' THEN
  FOR a IN SELECT id_liquidacion FROM sgi_asesores_privado.liquidaciones WHERE id_asesor=NEW.id_asesor AND hasta>=NEW.desde AND estado IN ('REVISADA','APROBADA') LOOP
   PERFORM sgi_asesores_privado.observar_liquidacion(NEW.id_asesor,(SELECT hasta FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=a),NULL,'Cambio de condición laboral');
  END LOOP;
 ELSIF TG_TABLE_NAME='com_comisiones' THEN
  IF OLD.id_estado_comision IS DISTINCT FROM NEW.id_estado_comision OR OLD.monto_comision_final IS DISTINCT FROM NEW.monto_comision_final THEN PERFORM sgi_asesores_privado.observar_liquidacion(NULL,NULL,NEW.id_comision,'Cambio de comisión'); END IF;
 ELSIF TG_TABLE_NAME='crm_solicitudes_anulacion' THEN
  IF NEW.id_venta IS NOT NULL AND NEW.estado NOT IN ('RECHAZADA','CANCELADA') THEN
   FOR a IN SELECT DISTINCT c.id_comision FROM public.com_comisiones c JOIN public.com_ventas_asesores va USING(id_venta_asesor) WHERE va.id_venta=NEW.id_venta LOOP
    PERFORM sgi_asesores_privado.observar_liquidacion(NULL,NULL,a,'Anulación de venta incluida en comisión');
   END LOOP;
   FOR a IN UPDATE sgi_asesores_privado.liquidaciones l SET estado='OBSERVADA'
    WHERE l.estado IN ('REVISADA','APROBADA') AND EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x CROSS JOIN LATERAL jsonb_array_elements(coalesce(x.detalle->'ventas','[]')) v WHERE x.id_liquidacion=l.id_liquidacion AND x.activo AND x.tipo='BONO' AND (v->>'id')::bigint=NEW.id_venta)
    RETURNING l.id_liquidacion LOOP
    INSERT INTO sgi_asesores_privado.liquidacion_eventos(id_liquidacion,evento,motivo) VALUES(a,'OBSERVADA','Anulación de venta incluida en meta de bono');
   END LOOP;
  END IF;
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_liq_asistencia AFTER INSERT OR UPDATE ON sgi_asesores_privado.asistencias FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente();
CREATE TRIGGER trg_liq_laboral AFTER INSERT OR UPDATE ON sgi_asesores_privado.condiciones_laborales FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente();
CREATE TRIGGER trg_liq_comision AFTER UPDATE ON public.com_comisiones FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente();
CREATE TRIGGER trg_liq_anulacion AFTER INSERT OR UPDATE OF estado ON public.crm_solicitudes_anulacion FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.liquidacion_cambio_fuente();
CREATE OR REPLACE FUNCTION public.sp_asesores_liquidaciones_listar_v1(p_actor bigint,p_periodo date) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.labor_configure');
 PERFORM sgi_asesores_privado.periodo_valido(p_periodo);
 RETURN jsonb_build_object(
 'asesores',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id_asesor,'nombre',a.nombre_completo) ORDER BY a.nombre_completo) FROM public.sp_listar_asesores() a),'[]'),
 'monedas',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id_moneda,'codigo',trim(codigo)) ORDER BY codigo) FROM public.cfg_monedas WHERE activo),'[]'),
 'bonos',coalesce((SELECT jsonb_agg(to_jsonb(b)||sgi_asesores_privado.bono_resultado(b)||jsonb_build_object('responsable',sgi_asesores_privado.nombre_actor(b.actor)) ORDER BY b.id_bono DESC) FROM sgi_asesores_privado.bonos b WHERE b.periodo=p_periodo),'[]'),
 'liquidaciones',coalesce((SELECT jsonb_agg(to_jsonb(l)||jsonb_build_object('revisadoNombre',sgi_asesores_privado.nombre_actor(l.revisado_por),'aprobadoNombre',sgi_asesores_privado.nombre_actor(l.aprobado_por),'eventos',(SELECT coalesce(jsonb_agg(to_jsonb(e)||jsonb_build_object('responsable',sgi_asesores_privado.nombre_actor(e.actor)) ORDER BY e.id),'[]') FROM sgi_asesores_privado.liquidacion_eventos e WHERE e.id_liquidacion=l.id_liquidacion)) ORDER BY l.id_liquidacion DESC) FROM sgi_asesores_privado.liquidaciones l WHERE l.periodo=p_periodo),'[]'));
END $$;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA sgi_asesores_privado FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.sp_asesores_bono_v1(bigint,bigint,date,text,text,integer,numeric,numeric,text),public.sp_asesores_preliquidar_v1(bigint,bigint,date),public.sp_asesores_liquidacion_revisar_v1(bigint,bigint,date,text,text),public.sp_asesores_liquidacion_decidir_v1(bigint,bigint,text,text,text),public.sp_asesores_liquidaciones_listar_v1(bigint,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_bono_v1(bigint,bigint,date,text,text,integer,numeric,numeric,text),public.sp_asesores_preliquidar_v1(bigint,bigint,date),public.sp_asesores_liquidacion_revisar_v1(bigint,bigint,date,text,text),public.sp_asesores_liquidacion_decidir_v1(bigint,bigint,text,text,text),public.sp_asesores_liquidaciones_listar_v1(bigint,date) TO sigi_app_user,sgi_backend_user,service_role;

CREATE OR REPLACE FUNCTION public.sp_asesores_bono_anular_v1(p_actor bigint,p_id bigint,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE b sgi_asesores_privado.bonos%ROWTYPE;
BEGIN
 SELECT * INTO b FROM sgi_asesores_privado.bonos WHERE id_bono=p_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Bono inexistente.'; END IF;
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure',b.id_asesor);
 PERFORM 1 FROM public.com_asesores WHERE id_asesor=b.id_asesor FOR UPDATE;
 SELECT * INTO b FROM sgi_asesores_privado.bonos WHERE id_bono=p_id FOR UPDATE;
 IF b.anulado_en IS NOT NULL OR EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidaciones WHERE id_asesor=b.id_asesor AND periodo=b.periodo AND estado<>'ANULADA') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Bono anulado o periodo reservado.'; END IF;
 IF p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 20 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento obligatorio.'; END IF;
 UPDATE sgi_asesores_privado.bonos SET anulado_en=now(),anulado_por=p_actor,motivo_anulacion=trim(p_motivo) WHERE id_bono=p_id;
 RETURN jsonb_build_object('id',p_id,'estado','ANULADO');
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_bono_anular_v1(bigint,bigint,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_bono_anular_v1(bigint,bigint,text) TO sigi_app_user,sgi_backend_user,service_role;
-- Blocks individual movements on reserved commission; future consolidated payments require separate implementation.
CREATE OR REPLACE FUNCTION sgi_asesores_privado.guard_liq_egreso() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
BEGIN
 IF NEW.id_comision IS NOT NULL AND EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos WHERE tipo='COMISION' AND origen=NEW.id_comision AND activo) THEN
  RAISE EXCEPTION 'ASESOR_CONFLICTO|Comisión reservada en liquidación; no admite desembolso individual.';
 END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_liq_guard_egreso BEFORE INSERT OR UPDATE OF id_comision,id_estado_movimiento_financiero,monto ON public.fin_movimientos FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_liq_egreso();
REVOKE ALL ON FUNCTION sgi_asesores_privado.guard_liq_egreso() FROM PUBLIC,anon,authenticated;
