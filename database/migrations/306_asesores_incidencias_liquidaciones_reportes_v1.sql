-- 306: integra incidencias en huella de liquidación y reportes, sin nuevos conceptos monetarios.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_asesores_privado.preliquidar(p_asesor bigint, p_periodo date, p_excluir bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE laborales_revision jsonb; pendientes_revision integer; fin date; dias_periodo integer; tipo text; items jsonb:='[]'; incidencias jsonb:='[]'; monedas integer[]; bruto numeric; com numeric; bon numeric; des numeric; neto numeric; faltan integer; pendientes integer; omitidos integer; datos jsonb; b sgi_asesores_privado.bonos%ROWTYPE; res jsonb; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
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
 AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'confirmado')::numeric=0 AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'pendientes')::int=(SELECT count(*) FROM sgi_asesores_privado.liquidacion_conceptos x JOIN sgi_asesores_privado.fin_operaciones o ON o.tipo='LIQUIDACION' AND o.origen=x.id_liquidacion AND o.estado='PENDIENTE' WHERE x.id_liquidacion=p_excluir AND x.tipo='COMISION' AND x.origen=c.id_comision AND x.activo) AND (sgi_asesores_privado.desembolso_comision(c.id_comision)->>'inconsistentes')::int=0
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
 IF tipo='INTERNO' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('fecha',x.f,'id',x.r->'id','version',x.r->'version','estado',x.r->'estado','decision',x.r->'decision','datos',x.r->'datos') ORDER BY x.f),'[]'),count(*) FILTER(WHERE x.r->>'estado'<>'RESUELTA')
  INTO laborales_revision,pendientes_revision FROM (SELECT g::date f,sgi_asesores_privado.incidencia_estado(p_asesor,g::date) r FROM generate_series(p_periodo::timestamp,fin::timestamp,interval '1 day') g) x WHERE x.r IS NOT NULL;
  IF pendientes_revision>0 THEN incidencias:=incidencias||jsonb_build_array('INCIDENCIAS_LABORALES_POR_EVALUAR:'||pendientes_revision); END IF;
  IF jsonb_array_length(laborales_revision)>0 THEN datos:=datos||jsonb_build_object('revisionLaboral',laborales_revision,'incidencias',incidencias); END IF;
 END IF;
 RETURN datos||jsonb_build_object('huella',encode(sha256(convert_to(datos::text,'UTF8')),'hex'),'listo',jsonb_array_length(incidencias)=0);
END $function$
;

-- Bloque 7: consultas de gestión, sin modificaciones económicas.
CREATE OR REPLACE FUNCTION public.sp_asesores_reportes_v1(p_actor bigint,p_desde date,p_hasta date,p_asesor bigint DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE laboral boolean; comercial boolean; financiero boolean; ids bigint[]; result jsonb; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.view');
 IF p_desde IS NULL OR p_hasta IS NULL OR NOT isfinite(p_desde) OR NOT isfinite(p_hasta) OR p_hasta<p_desde OR p_hasta-p_desde>365 OR p_hasta>hoy THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Seleccione un periodo histórico de hasta 366 días.'; END IF;
 laboral:=public.fn_usuario_tiene_permiso_seguridad(p_actor,'advisors.labor_configure');
 comercial:=public.fn_usuario_tiene_permiso_seguridad(p_actor,'advisors.commercial_configure');
 financiero:=public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view');
 SELECT array_agg(a.id_asesor) INTO ids FROM public.com_asesores a WHERE EXISTS(SELECT 1 FROM public.sp_listar_asesores() o WHERE o.id_asesor=a.id_asesor) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_asesor=a.id_asesor) OR EXISTS(SELECT 1 FROM sgi_asesores_privado.altas_externas c WHERE c.id_asesor=a.id_asesor) OR EXISTS(SELECT 1 FROM public.com_ventas_asesores va JOIN public.com_comisiones co USING(id_venta_asesor) WHERE va.id_asesor=a.id_asesor AND co.snapshot_motor IS NOT NULL);
 IF p_asesor IS NOT NULL AND NOT coalesce(p_asesor=ANY(ids),false) THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Asesor fuera del expediente autorizado.'; END IF;
 WITH personas AS (
 SELECT a.id_asesor id,a.codigo,concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno) nombre,t.codigo tipo,e.codigo estado,EXISTS(SELECT 1 FROM public.sp_listar_asesores() o WHERE o.id_asesor=a.id_asesor) operativo
 FROM public.com_asesores a JOIN public.core_personas p USING(id_persona) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor) JOIN public.cfg_estados_asesor e USING(id_estado_asesor) WHERE a.id_asesor=ANY(ids)
 ), ventas AS (
 SELECT va.id_asesor "idAsesor",v.id_venta id,v.codigo,(v.fecha_venta AT TIME ZONE 'America/Lima')::date fecha,(ev.d->>'fechaFirma')::date firma,trim(m.codigo) moneda,v.precio_venta precio,va.porcentaje_participacion participacion,round(v.precio_venta*va.porcentaje_participacion/100,2) atribuido,e.codigo<>'ANULADA' AND coalesce((ev.d->>'elegible')::boolean,false) AND sgi_asesores_privado.anulacion_bloqueante(v.id_venta) IS NULL AND (SELECT sum(z.porcentaje_participacion) FROM public.com_ventas_asesores z WHERE z.id_venta=v.id_venta)=100 elegible,ev.d->>'motivo' motivo,e.codigo estado
 FROM public.com_ventas_asesores va JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_monedas m USING(id_moneda) JOIN public.cfg_estados_venta e USING(id_estado_venta) CROSS JOIN LATERAL(SELECT sgi_asesores_privado.elegibilidad(v.id_venta) d) ev
 WHERE va.id_asesor=ANY(ids) AND (p_asesor IS NULL OR va.id_asesor=p_asesor) AND ((v.fecha_venta AT TIME ZONE 'America/Lima')::date BETWEEN p_desde AND p_hasta OR (ev.d->>'fechaFirma')::date BETWEEN p_desde AND p_hasta)
 ), comisiones AS (
 SELECT co.id_comision id,va.id_asesor "idAsesor",co.codigo,v.codigo venta,trim(m.codigo) moneda,co.monto_comision_final monto,(co.fecha_generacion AT TIME ZONE 'America/Lima')::date fecha,(co.fecha_pago AT TIME ZONE 'America/Lima')::date pagado,e.codigo estado,
 CASE WHEN e.codigo='ANULADA' THEN 'ANULADA' WHEN e.codigo='PAGADA' THEN 'PAGADA' WHEN sgi_asesores_privado.anulacion_bloqueante(v.id_venta) IS NOT NULL THEN 'BLOQUEADA' WHEN q.id_liquidacion IS NOT NULL THEN 'RESERVADA' ELSE e.codigo END situacion,q.id_liquidacion "idLiquidacion"
 FROM public.com_comisiones co JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.ven_ventas v USING(id_venta) JOIN public.cfg_monedas m ON m.id_moneda=co.id_moneda JOIN public.cfg_estados_comision e USING(id_estado_comision)
 LEFT JOIN LATERAL(SELECT x.id_liquidacion FROM sgi_asesores_privado.liquidacion_conceptos x WHERE x.tipo='COMISION' AND x.origen=co.id_comision AND x.activo LIMIT 1) q ON true
 WHERE co.snapshot_motor IS NOT NULL AND va.id_asesor=ANY(ids) AND (p_asesor IS NULL OR va.id_asesor=p_asesor) AND ((co.fecha_generacion AT TIME ZONE 'America/Lima')::date BETWEEN p_desde AND p_hasta OR (co.fecha_pago AT TIME ZONE 'America/Lima')::date BETWEEN p_desde AND p_hasta)
 )
 SELECT jsonb_build_object('desde',p_desde,'hasta',p_hasta,'corte',hoy,'laboral',laboral,'comercial',comercial,'financiero',financiero,
 'asesores',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.nombre) FROM personas p),'[]'),
 'ventas',coalesce((SELECT jsonb_agg(to_jsonb(v) ORDER BY v.fecha DESC,v.id) FROM ventas v),'[]'),
 'comisiones',coalesce((SELECT jsonb_agg(to_jsonb(c) ORDER BY c.fecha DESC,c.id) FROM comisiones c),'[]'),
 'condiciones',CASE WHEN laboral THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id_condicion,'idAsesor',c.id_asesor,'desde',c.desde,'sueldo',c.sueldo_mensual,'moneda',trim(m.codigo),'esquema',c.esquema,'horario',h.nombre,'contado',c.tasa_contado,'financiada',c.tasa_financiada,'responsable',sgi_asesores_privado.nombre_actor(c.generado_por)) ORDER BY c.desde DESC,c.id_condicion) FROM sgi_asesores_privado.condiciones_laborales c JOIN public.cfg_monedas m USING(id_moneda) JOIN public.rrhh_horarios h USING(id_horario) WHERE c.id_asesor=ANY(ids) AND (p_asesor IS NULL OR c.id_asesor=p_asesor) AND c.desde<=p_hasta AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales n WHERE n.id_asesor=c.id_asesor AND n.desde>c.desde AND n.desde<=p_desde)),'[]') ELSE '[]'::jsonb END,
 'externas',CASE WHEN comercial THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id_condicion,'idAsesor',c.id_asesor,'desde',c.desde,'contado',c.tasa_contado,'financiada',c.tasa_financiada,'responsable',sgi_asesores_privado.nombre_actor(c.generado_por)) ORDER BY c.desde DESC,c.id_condicion) FROM sgi_asesores_privado.condiciones_externas c WHERE c.id_asesor=ANY(ids) AND (p_asesor IS NULL OR c.id_asesor=p_asesor) AND c.desde<=p_hasta AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_externas n WHERE n.id_asesor=c.id_asesor AND n.desde>c.desde AND n.desde<=p_desde)),'[]') ELSE '[]'::jsonb END,
 'asistencias',CASE WHEN laboral THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id_asistencia,'idAsesor',a.id_asesor,'fecha',a.fecha,'estado',a.estado,'minutos',a.minutos_programados,'descuento',a.descuento_propuesto,'moneda',trim(m.codigo),'responsable',sgi_asesores_privado.nombre_actor(a.actor)) ORDER BY a.fecha DESC,a.id_asistencia) FROM sgi_asesores_privado.asistencias a JOIN public.cfg_monedas m USING(id_moneda) WHERE a.id_asesor=ANY(ids) AND (p_asesor IS NULL OR a.id_asesor=p_asesor) AND a.fecha BETWEEN p_desde AND p_hasta),'[]') ELSE '[]'::jsonb END,
 'incidenciasLaborales',CASE WHEN laboral THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',coalesce((x.r->>'id')::bigint,0),'idAsesor',x.a,'fecha',x.f,'estado',x.r->>'estado','tipo',x.r->>'tipo','decision',x.r->>'decision','alertas',x.r->'datos'->'alertas','tardanza',x.r->'datos'->'tardanza','anticipada',x.r->'datos'->'anticipada','adicional',x.r->'datos'->'adicional') ORDER BY x.f DESC,x.a) FROM (SELECT a.id_asesor a,g::date f,sgi_asesores_privado.incidencia_estado(a.id_asesor,g::date) r FROM public.com_asesores a CROSS JOIN generate_series(p_desde::timestamp,p_hasta::timestamp,interval '1 day') g WHERE a.id_asesor=ANY(ids) AND (p_asesor IS NULL OR a.id_asesor=p_asesor)) x WHERE x.r IS NOT NULL),'[]') ELSE '[]'::jsonb END,
 'bonos',CASE WHEN laboral THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',b.id_bono,'idAsesor',b.id_asesor,'periodo',b.periodo,'nombre',b.nombre,'tipo',b.tipo,'moneda',trim(m.codigo),'monto',b.monto,'meta',b.meta,'avance',r.d->'avance','cumple',r.d->'cumple','estado',CASE WHEN b.anulado_en IS NOT NULL THEN 'ANULADO' WHEN (r.d->>'cumple')::boolean THEN 'CUMPLE' ELSE 'META_PENDIENTE' END,'responsable',sgi_asesores_privado.nombre_actor(b.actor)) ORDER BY b.periodo DESC,b.id_bono) FROM sgi_asesores_privado.bonos b JOIN public.cfg_monedas m USING(id_moneda) CROSS JOIN LATERAL(SELECT sgi_asesores_privado.bono_resultado(b) d)r WHERE b.id_asesor=ANY(ids) AND (p_asesor IS NULL OR b.id_asesor=p_asesor) AND b.periodo<=p_hasta AND sgi_asesores_privado.fin_quincena(b.periodo)>=p_desde),'[]') ELSE '[]'::jsonb END,
 'liquidaciones',CASE WHEN laboral THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',l.id_liquidacion,'idAsesor',l.id_asesor,'periodo',l.periodo,'hasta',l.hasta,'estado',l.estado,'moneda',trim(m.codigo),'sueldo',l.snapshot->'sueldo','comisiones',l.snapshot->'comisiones','bonos',l.snapshot->'bonos','descuentos',l.snapshot->'descuentos','total',l.total,'items',l.snapshot->'items','revisado',sgi_asesores_privado.nombre_actor(l.revisado_por),'aprobado',sgi_asesores_privado.nombre_actor(l.aprobado_por),'pago',CASE WHEN o.estado='CONFIRMADO' THEN jsonb_build_object('codigo','ASE-FIN-'||o.id,'fecha',o.fecha_bancaria,'confirmado',sgi_asesores_privado.nombre_actor(o.decisor),'referencia',CASE WHEN financiero THEN o.referencia END) END) ORDER BY l.periodo DESC,l.id_liquidacion) FROM sgi_asesores_privado.liquidaciones l JOIN public.cfg_monedas m USING(id_moneda) LEFT JOIN sgi_asesores_privado.fin_operaciones o ON o.tipo='LIQUIDACION' AND o.origen=l.id_liquidacion AND o.estado='CONFIRMADO' WHERE l.id_asesor=ANY(ids) AND (p_asesor IS NULL OR l.id_asesor=p_asesor) AND l.periodo<=p_hasta AND l.hasta>=p_desde),'[]') ELSE '[]'::jsonb END,
 'recuperaciones',CASE WHEN comercial THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',r.id_recuperacion,'idAsesor',va.id_asesor,'comision',co.codigo,'moneda',trim(m.codigo),'fecha',(r.creado_en AT TIME ZONE 'America/Lima')::date,'estado',r.estado,'autorizado',r.monto_autorizado,'cobrado',s.cobrado,'pendiente',s.pendiente,'saldo',r.monto_autorizado-s.cobrado) ORDER BY r.id_recuperacion DESC) FROM sgi_asesores_privado.recuperaciones r JOIN public.com_comisiones co USING(id_comision) JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.cfg_monedas m ON m.id_moneda=r.id_moneda CROSS JOIN LATERAL(SELECT coalesce(sum(o.monto) FILTER(WHERE o.estado='CONFIRMADO'),0) cobrado,coalesce(sum(o.monto) FILTER(WHERE o.estado='PENDIENTE'),0) pendiente FROM sgi_asesores_privado.fin_operaciones o WHERE o.tipo='RECUPERACION' AND o.origen=r.id_recuperacion)s WHERE va.id_asesor=ANY(ids) AND (p_asesor IS NULL OR va.id_asesor=p_asesor) AND ((r.creado_en AT TIME ZONE 'America/Lima')::date BETWEEN p_desde AND p_hasta OR r.estado='RECUPERACION_AUTORIZADA' AND r.monto_autorizado>s.cobrado)),'[]') ELSE '[]'::jsonb END,
 'pagos',CASE WHEN financiero AND laboral THEN coalesce((SELECT jsonb_agg(jsonb_build_object('id',o.id,'idAsesor',o.id_asesor,'tipo',o.tipo,'origen',o.origen,'fecha',o.fecha_bancaria,'moneda',trim(m.codigo),'monto',o.monto,'estado',o.estado,'referencia',o.referencia,'responsable',sgi_asesores_privado.nombre_actor(o.actor),'confirmado',sgi_asesores_privado.nombre_actor(o.decisor)) ORDER BY o.fecha_bancaria DESC,o.id) FROM sgi_asesores_privado.fin_operaciones o JOIN public.cfg_monedas m ON m.id_moneda=o.id_moneda WHERE o.id_asesor=ANY(ids) AND (p_asesor IS NULL OR o.id_asesor=p_asesor) AND o.fecha_bancaria BETWEEN p_desde AND p_hasta),'[]') ELSE '[]'::jsonb END) INTO result;
 RETURN result;
END $$;
-- Avisos derivados de estados reales. Sin correos, sin mutaciones, sin datos remunerativos.

COMMIT;
