DO $$
DECLARE d date:=rrhh_contratos_privado.hoy(); p date:=(date_trunc('month',d)-interval '1 month')::date; w bigint; c bigint; r jsonb; l bigint; a bigint; otro bigint; b sgi_asesores_privado.bonos%ROWTYPE; ex bigint; inc bigint; dia date;
BEGIN
 -- Resolver el conflicto artificial de la prueba anterior sin alterar los casos de regresión.
 SELECT id_trabajador INTO STRICT w FROM public.rrhh_trabajadores WHERE codigo='QA-MOTOR-343';
 SELECT id_liquidacion INTO STRICT l FROM sgi_asesores_privado.liquidaciones WHERE id_asesor=3430 AND periodo=p;
 UPDATE sgi_asesores_privado.liquidaciones SET estado='ANULADA' WHERE id_trabajador=w AND periodo=p;
 -- Una mutación laboral por trabajador observa la revisión comercial aunque la
 -- asistencia original no tenga enlace id_asesor.
 PERFORM sgi_asesores_privado.proteger_periodo_laboral(w,p,p+14,'Cambio laboral sintético');
 IF (SELECT estado FROM sgi_asesores_privado.liquidaciones WHERE id_liquidacion=l)<>'OBSERVADA' THEN RAISE EXCEPTION 'FAIL: revisión comercial no observada'; END IF;
 UPDATE sgi_asesores_privado.liquidaciones SET estado='APROBADA' WHERE id_liquidacion=l;
 -- El cierre real es comprobado sin simular egresos en producción.
 UPDATE sgi_asesores_privado.liquidaciones SET estado='PAGADA' WHERE id_liquidacion=l;
 BEGIN PERFORM sgi_asesores_privado.proteger_periodo_laboral(w,p,p+14,'Intento de modificación tras pago'); RAISE EXCEPTION 'FAIL: periodo comercial pagado editable'; EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'ASESOR_CONFLICTO%' THEN RAISE; END IF; END;
 -- Comisión: tasas anteriores y actuales distintas, la firma determina el importe.
 INSERT INTO public.core_personas VALUES(3440,'Comisión histórica','QA','',true);
 INSERT INTO public.rrhh_trabajadores(id_persona,codigo,id_cargo,id_tipo_vinculo_laboral,id_estado_trabajador,fecha_ingreso)
 VALUES(3440,'QA-COM-344',2,3,1,d-10) RETURNING id_trabajador INTO w;
 INSERT INTO rrhh_contratos_privado.contratos(id_trabajador,modalidad,fecha_inicio,motivo,id_usuario_registro)
 VALUES(w,'INDETERMINADO',d-10,'Contrato sintético comercial',1);
 c:=sgi_asesores_privado.insertar_condicion_rrhh(1,w,d-10,NULL,'Condición comisionista histórica',jsonb_build_object('modalidad','SOLO_COMISION','monto',0));
 INSERT INTO public.com_asesores VALUES(3440,3440,1,1,d-10,NULL);
 INSERT INTO sgi_asesores_privado.tasas_comision_asesor(id_asesor,id_trabajador,desde,usar_general,tasa_contado,tasa_financiada,motivo,generado_por)
 VALUES(3440,w,d-10,false,4,2,'Tasa histórica fixture',1),(3440,w,d,false,6,3,'Tasa vigente fixture',1);
 INSERT INTO public.com_ventas_asesores VALUES(34401,34401,3440,100,true),(34402,34402,3440,100,true);
 INSERT INTO public.ven_contratos VALUES(34401,34401,d-1),(34402,34402,d-11);
 r:=sgi_asesores_privado.previsualizar(34401,true);
 IF (r->>'totalComision')::numeric IS DISTINCT FROM 400 OR r->>'politicaReferencia' IS DISTINCT FROM 'FECHA_FIRMA' THEN RAISE EXCEPTION 'FAIL: regularización usa tasa actual %',r; END IF;
 r:=sgi_asesores_privado.previsualizar(34402,false);
 IF r->>'motivo' IS DISTINCT FROM 'RELACION_COMERCIAL_NO_VIGENTE_EN_FIRMA' THEN RAISE EXCEPTION 'FAIL: atribución fuera de vigencia %',r; END IF;
 INSERT INTO public.ven_ventas VALUES(34403,1,'QA-VENTA-344',10000,1);
 INSERT INTO public.ven_contratos VALUES(34403,34403,d);
 INSERT INTO public.com_ventas_asesores VALUES(34403,34403,3440,60,true),(34404,34403,31,40,true);
 b.id_asesor:=3440;b.tipo:='META_VENTAS';b.meta:=1;b.periodo:=sgi_asesores_privado.quincena_de_dia(d);b.id_moneda:=1;
 IF (sgi_asesores_privado.bono_resultado(b)->>'cumple')::boolean IS DISTINCT FROM false THEN RAISE EXCEPTION 'FAIL: bono con atribución inválida'; END IF;
 UPDATE public.com_ventas_asesores SET es_principal=false WHERE id_venta_asesor=34404;
 IF (sgi_asesores_privado.bono_resultado(b)->>'cumple')::boolean IS DISTINCT FROM true THEN RAISE EXCEPTION 'FAIL: bono por venta compartida válida'; END IF;
 r:=sgi_asesores_privado.previsualizar(34403,false);
 IF (r->>'elegible')::boolean IS DISTINCT FROM true OR jsonb_array_length(r->'items')<>2 THEN RAISE EXCEPTION 'FAIL: comisión compartida %',r; END IF;
 -- La aprobación humana de un permiso sin marcas registra exclusión, no falta.
 SELECT id_trabajador INTO STRICT ex FROM public.rrhh_trabajadores WHERE codigo='QA-TAR-342';
 dia:=d-3;
 r:=public.sp_rrhh_incidencia_solicitar_v1(1,ex,dia,'VACACIONES','Vacaciones sintéticas autorizadas',false); inc:=(r->>'id')::bigint;
 PERFORM public.sp_rrhh_incidencia_decidir_v1(1,ex,dia,1,'SIN_AJUSTE','Vacaciones aprobadas en prueba aislada');
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.asistencias WHERE id_trabajador=ex AND fecha=dia AND estado='EXCLUIDA' AND descuento_propuesto=0) OR sgi_asesores_privado.incidencia_estado_rrhh(ex,dia)->>'estado' IS DISTINCT FROM 'RESUELTA' THEN RAISE EXCEPTION 'FAIL: exclusión oficial'; END IF;
 RAISE NOTICE 'RRHH 344: vigencia de tasas y atribución, bono compartido, cierre comercial y exclusión';
END $$;
