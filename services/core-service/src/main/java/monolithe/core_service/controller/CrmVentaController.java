
package monolithe.core_service.controller;

import jakarta.validation.Valid;
import lombok.RequiredArgsConstructor;
import monolithe.core_service.dto.FormalizarVentaCrmRequest;
import monolithe.core_service.dto.CorregirDatosPersonalesCrmRequest;
import monolithe.core_service.service.CrmVentaService;
import monolithe.core_service.dto.CancelarVentaPendienteRequest;
import monolithe.core_service.dto.RegistrarEvidenciaContratoRequest;
import monolithe.core_service.service.CrmContratoStorageService;
import monolithe.core_service.dto.ConfirmarFirmaContratoRequest;
import monolithe.core_service.dto.RegistrarSeparacionCrmRequest;
import monolithe.core_service.dto.PrepararCargaVoucherSeparacionRequest;
import monolithe.core_service.dto.PrepararCargaVoucherVentaRequest;
import monolithe.core_service.dto.PrepararCargaVoucherCuotaRequest;
import monolithe.core_service.dto.PrepararCargaVoucherInicialRequest;
import monolithe.core_service.dto.RegistrarVoucherCuotaPendienteRequest;
import monolithe.core_service.dto.EnlaceCargaVoucherCuotaResponse;
import monolithe.core_service.dto.RevisarVoucherSeparacionRequest;
import monolithe.core_service.dto.RevisarComprobanteVentaRequest;
import monolithe.core_service.dto.ConciliarCobroVentaRequest;
import monolithe.core_service.dto.CrearCuentaReceptoraRequest;
import monolithe.core_service.dto.CrearOperacionAgrupadaRequest;
import monolithe.core_service.dto.ConfigurarDesgloseVentaRequest;
import monolithe.core_service.dto.ConciliarDesgloseVentaRequest;
import monolithe.core_service.dto.ReiniciarDesgloseVentaRequest;
import monolithe.core_service.dto.PrepararSubsanacionVentaRequest;
import monolithe.core_service.dto.ConfirmarSubsanacionVentaRequest;
import monolithe.core_service.dto.EnlaceCargaVoucherResponse;
import monolithe.core_service.dto.EnlaceLecturaVoucherResponse;
import monolithe.core_service.service.CrmSeparacionStorageService;
import monolithe.core_service.service.CrmAnulacionStorageService;

import org.springframework.http.HttpStatus;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.server.ResponseStatusException;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;

import tools.jackson.databind.JsonNode;
import lombok.extern.slf4j.Slf4j;

@RestController
@RequestMapping("/api/core/crm")
@RequiredArgsConstructor
@Slf4j
public class CrmVentaController {

        private final CrmVentaService service;
        private final CrmContratoStorageService storageService;
        private final CrmSeparacionStorageService separacionStorageService;
        private final CrmAnulacionStorageService anulacionStorageService;

        public record CambiarInteresOperacionRequest(Long idProyectoAnterior, String motivo) {}

        @PostMapping("/prospectos/{idProspecto}/intereses/cambio/{idProyecto}")
        @PreAuthorize("hasAuthority('sales.create') and hasAuthority('crm.view') and hasAuthority('crm.edit')")
        public JsonNode cambiarInteresOperacion(@AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idProspecto, @PathVariable Long idProyecto,
                @RequestBody CambiarInteresOperacionRequest request) {
            return service.cambiarInteresOperacion(obtenerActor(jwt), idProspecto,
                request.idProyectoAnterior(), idProyecto, request.motivo());
        }

        @PostMapping("/prospectos/{idProspecto}/intereses/recompra/{idProyecto}")
        @PreAuthorize("hasAuthority('sales.create') and hasAuthority('crm.view')")
        public JsonNode registrarInteresRecompra(@AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idProspecto, @PathVariable Long idProyecto) {
            return service.registrarInteresRecompra(obtenerActor(jwt), idProspecto, idProyecto);
        }

        @GetMapping("/ventas/etapas-comerciales")
        @PreAuthorize("hasAuthority('sales.create') and hasAuthority('lots.view')")
        public ResponseEntity<JsonNode> etapasComercialesOperacion(@AuthenticationPrincipal Jwt jwt,
                @RequestParam Long idProspecto, @RequestParam Long idProyecto,
                @RequestParam(defaultValue="false") boolean incluirReservas) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.etapasComercialesOperacion(obtenerActor(jwt), idProspecto, idProyecto, incluirReservas));
        }

        @PostMapping("/ventas/validar")
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode validarVenta(
                        @AuthenticationPrincipal Jwt jwt,
                        @Valid @RequestBody FormalizarVentaCrmRequest request) {

                return service.validar(obtenerActor(jwt), request);
        }

        // Expediente de lote: lectura de operaciones comerciales con alcance por actor.
        @GetMapping("/lotes/{idLote}/historial-comercial")
        @PreAuthorize("hasAuthority('lots.view') and hasAuthority('sales.view')")
        public JsonNode historialComercialLote(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idLote) {
                return service.historialComercialLote(obtenerActor(jwt), idLote);
        }

        @GetMapping("/prospectos/{idProspecto}/lotes-reservados")
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode listarLotesReservadosDelProspecto(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idProspecto) {

                return service.listarLotesReservadosDelProspecto(
                                obtenerActor(jwt),
                                idProspecto);
        }

        @GetMapping("/prospectos/{idProspecto}/datos-comprador-venta")
        @PreAuthorize("hasAuthority('sales.create') and hasAuthority('crm.view')")
        public JsonNode datosCompradorParaVenta(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idProspecto) {
                return service.datosCompradorParaVenta(obtenerActor(jwt), idProspecto);
        }

        @GetMapping("/prospectos/{idProspecto}/reservas-vigentes-venta")
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode listarReservasVigentesParaVenta(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idProspecto) {
                return service.listarReservasVigentesParaVenta(
                                obtenerActor(jwt), idProspecto);
        }

        @GetMapping("/prospectos/{idProspecto}/verificar-compra")
        @PreAuthorize("hasAuthority('crm.view')")
        public JsonNode verificarComprador(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idProspecto) {

                return service.verificarComprador(
                                obtenerActor(jwt),
                                idProspecto);
        }

        @PostMapping("/ventas/operaciones-agrupadas")
        @PreAuthorize("hasAuthority('sales.create')")
        public ResponseEntity<JsonNode> crearOperacionAgrupada(
                @AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody CrearOperacionAgrupadaRequest request) {
            return ResponseEntity.status(HttpStatus.CREATED)
                    .cacheControl(CacheControl.noStore())
                    .body(service.crearOperacionAgrupada(obtenerActor(jwt),request));
        }

        @GetMapping("/ventas/operaciones-agrupadas")
        @PreAuthorize("(hasAuthority('sales.view')) and (!hasAuthority('ROLE_FINANZAS') or hasAnyAuthority('ROLE_GERENCIA','ROLE_SUPERVISOR_COMERCIAL','ROLE_ASESOR','ROLE_ASESORIA_LEGAL','ROLE_ADMINISTRADOR'))")
        public ResponseEntity<JsonNode> listarOperacionesAgrupadas(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue="1") Integer pagina,
                @RequestParam(defaultValue="20") Integer tamano) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.listarOperacionesAgrupadas(obtenerActor(jwt),pagina,tamano));
        }

        @PostMapping("/ventas/operaciones-agrupadas/{idOperacion}/vinculos/{idVenta}")
        @PreAuthorize("hasAuthority('sales.create')")
        public ResponseEntity<JsonNode> vincularVentaAgrupada(
                @AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idOperacion,@PathVariable Long idVenta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.vincularVentaAgrupada(obtenerActor(jwt),idOperacion,idVenta));
        }

        @PostMapping("/ventas/pendientes/multiple")
        @ResponseStatus(HttpStatus.CREATED)
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode registrarVentasMultiples(@AuthenticationPrincipal Jwt jwt,
                @RequestBody JsonNode request) {
            return service.registrarVentasMultiples(obtenerActor(jwt),request==null?null:request.get("ventas"));
        }

        @PostMapping("/ventas/pendientes")
        @ResponseStatus(HttpStatus.CREATED)
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode registrarVentaPendiente(
                        @AuthenticationPrincipal Jwt jwt,
                        @Valid @RequestBody FormalizarVentaCrmRequest request) {

                return service.registrarVentaPendiente(
                                obtenerActor(jwt),
                                request);
        }

        @PostMapping("/ventas/preparar-comprobante")
        @PreAuthorize("hasAuthority('sales.create')")
        public EnlaceCargaVoucherResponse prepararComprobanteVenta(
                        @AuthenticationPrincipal Jwt jwt,
                        @Valid @RequestBody PrepararCargaVoucherVentaRequest request) {
                return separacionStorageService.prepararCargaVenta(obtenerActor(jwt), request);
        }

        @PostMapping("/separaciones/preparar-comprobante")
        @PreAuthorize("hasAuthority('sales.create')")
        public EnlaceCargaVoucherResponse prepararComprobanteSeparacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @Valid @RequestBody PrepararCargaVoucherSeparacionRequest request) {

                return separacionStorageService.prepararCarga(
                                obtenerActor(jwt),
                                request);
        }

        public record LoteInteresRequest(Long idProyecto, Long idLote, Long idLoteAnterior, String motivo) {}
        @PostMapping("/prospectos/{idProspecto}/intereses/lote")
        @PreAuthorize("hasAuthority('crm.view') and hasAuthority('crm.edit')")
        public JsonNode cambiarLoteInteres(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idProspecto,
                @RequestBody LoteInteresRequest req) {
            return service.cambiarLoteInteres(obtenerActor(jwt),idProspecto,req.idProyecto(),req.idLote(),req.idLoteAnterior(),req.motivo());
        }

        public record SeparacionesMultiplesRequest(
            @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Size(min=2,max=20)
            java.util.List<@jakarta.validation.constraints.NotNull @Valid RegistrarSeparacionCrmRequest> lotes) {}
        @PostMapping("/separaciones/acumulada")
        @ResponseStatus(HttpStatus.CREATED)
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode registrarSeparacionAcumulada(@AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody monolithe.core_service.dto.RegistrarSeparacionAcumuladaRequest req) {
            Long actor=obtenerActor(jwt);
            if(req.abonos().stream().anyMatch(a->a.idCuentaFinanciera()==null||a.idCuentaFinanciera()<=0)) throw new ResponseStatusException(HttpStatus.BAD_REQUEST,"Seleccione la cuenta receptora de cada abono.");
            JsonNode previo=service.buscarSeparacionAcumulada(actor,req);
            if(previo.path("encontrado").asBoolean(false)) return previo.path("resultado");
            separacionStorageService.verificarComprobantesAcumulados(actor,req);
            return service.registrarSeparacionAcumulada(actor,req);
        }

        @PostMapping("/separaciones/multiples")
        @ResponseStatus(HttpStatus.CREATED)
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode registrarSeparacionesMultiples(@AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody SeparacionesMultiplesRequest req) {
            return service.registrarSeparacionesMultiples(obtenerActor(jwt),req.lotes());
        }

        @PostMapping("/separaciones")
        @ResponseStatus(HttpStatus.CREATED)
        @PreAuthorize("hasAuthority('sales.create')")
        public JsonNode registrarSeparacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @Valid @RequestBody RegistrarSeparacionCrmRequest request) {

                return service.registrarSeparacion(
                                obtenerActor(jwt),
                                request);
        }

        @PostMapping("/finanzas/conciliaciones/separaciones/{idPago}/conciliar")
        @PreAuthorize("hasAuthority('finance.edit')")
        public JsonNode conciliarPagoSeparacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idPago,
                        @Valid @RequestBody ConciliarPagoSeparacionRequest request) {

                return service.conciliarPagoSeparacion(
                                obtenerActor(jwt),
                                idPago,
                                request.idCuentaFinanciera(),
                                request.idCategoria());
        }

        @GetMapping("/finanzas/conciliaciones/separaciones")
        @PreAuthorize("hasAuthority('finance.view')")
        public JsonNode listarConciliacionesSeparacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(defaultValue = "TODOS") String estado,
                        @RequestParam(required = false) String busqueda,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano,
                        @RequestParam(required=false) String metodo,
                        @RequestParam(required=false) Long idProyecto,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate desde,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate hasta,
                        @RequestParam(required=false) Long idCuenta) {

                return service.listarConciliacionesSeparacion(obtenerActor(jwt),estado,busqueda,pagina,tamano,metodo,desde,hasta,idProyecto,idCuenta);
        }

        /** Búsqueda controlada de cuotas y métodos de pago, sólo Finanzas. */
        @GetMapping("/finanzas/vouchers/cuotas/opciones")
        @PreAuthorize("hasAuthority('finance.create')")
        public ResponseEntity<JsonNode> opcionesRegistroVoucherCuota(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(required=false) String busqueda,
                @RequestParam(defaultValue="60") Integer limite) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.opcionesRegistroVoucherCuota(
                            obtenerActor(jwt),busqueda,limite));
        }

        /** Emite URL de carga firmada para venta/cuota/monto validados.
         * No registra un pago ni afecta saldos en este paso.
         */
        @PostMapping("/finanzas/vouchers/cuotas/preparar-carga")
        @PreAuthorize("hasAuthority('finance.create')")
        public ResponseEntity<EnlaceCargaVoucherCuotaResponse> prepararCargaVoucherCuota(
                @AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody PrepararCargaVoucherCuotaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(separacionStorageService.prepararCargaCuota(
                            obtenerActor(jwt),request));
        }

        /** Un único cobro para todas las cuotas seleccionadas, con archivos privados. */
        @PostMapping("/finanzas/vouchers/cuotas/preparar-cobro")
        @PreAuthorize("hasAuthority('finance.create') and hasAuthority('finance.view')")
        public ResponseEntity<java.util.Map<String,Object>> prepararCobroCuotas(
                @AuthenticationPrincipal Jwt jwt, @RequestBody JsonNode request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(separacionStorageService.prepararCobroCuotas(obtenerActor(jwt),request));
        }

        @GetMapping("/finanzas/vouchers/cuotas/{idVoucher}/archivos/{idArchivo}/url-firmada")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> leerArchivoCobroCuotas(
                @AuthenticationPrincipal Jwt jwt, @PathVariable Long idVoucher,
                @PathVariable java.util.UUID idArchivo) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(separacionStorageService.prepararLecturaArchivoCuotas(obtenerActor(jwt),idVoucher,idArchivo));
        }

        /** Finaliza carga real y registra pago REGISTRADO/voucher PENDIENTE.
         * La cuota no se abona antes de la confirmación por Finanzas.
         */
        @PostMapping("/finanzas/vouchers/cuotas/registrar")
        @PreAuthorize("hasAuthority('finance.create')")
        public ResponseEntity<JsonNode> registrarVoucherCuotaPendiente(
                @AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody RegistrarVoucherCuotaPendienteRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.registrarVoucherCuotaPendiente(
                            obtenerActor(jwt),request.idCarga()));
        }

        /** Mora de cuotas de la cartera financiera. No modifica saldos. */
        @GetMapping("/finanzas/cuotas/vencidas")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> cuotasVencidasFinanzas(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue="1") Integer pagina,
                @RequestParam(defaultValue="15") Integer tamano,
                @RequestParam(required=false) String busqueda,
                @RequestParam(required=false) Long idProyecto,
                @RequestParam(defaultValue="TODOS") String metodo,
                @RequestParam(required=false) Long idCuenta,
                @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate desde,
                @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate hasta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.cuotasVencidasFinanzas(obtenerActor(jwt),pagina,tamano,busqueda,idProyecto,metodo,desde,hasta,idCuenta));
        }

        /** Solo Finanzas: no mezclar comprobantes de cuotas con separaciones. */
        @GetMapping("/finanzas/vouchers/cuotas")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> listarVouchersCuotas(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue="TODOS") String estado,
                @RequestParam(required=false) String busqueda,
                @RequestParam(defaultValue="1") Integer pagina,
                @RequestParam(defaultValue="20") Integer tamano,
                @RequestParam(required=false) String destino,
                @RequestParam(required=false) Long idProyecto,
                @RequestParam(defaultValue="TODOS") String metodo,
                @RequestParam(required=false) Long idCuenta,
                @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate desde,
                @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate hasta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.listarVouchersCuotas(
                            obtenerActor(jwt),estado,busqueda,pagina,tamano,destino,idProyecto,metodo,desde,hasta,idCuenta));
        }

        /** Conciliación integral: los indicadores no alteran la contabilidad. */
        @GetMapping("/finanzas/conciliacion-integral")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> conciliacionIntegral(
            @AuthenticationPrincipal Jwt jwt,
            @RequestParam(defaultValue="TODOS") String estado,
            @RequestParam(required=false) String busqueda,
            @RequestParam(defaultValue="1") Integer pagina,
            @RequestParam(defaultValue="20") Integer tamano,
            @RequestParam(required=false) String ambito) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.conciliacionFinanciera(
                    obtenerActor(jwt),estado,busqueda,pagina,tamano,ambito));
        }

        /** Seguimiento auditado de incidencias. No declara un pago conciliado. */
        @PutMapping("/finanzas/conciliacion-integral/pagos/{idPago}/revision")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> marcarConciliacion(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable Long idPago,
            @Valid @RequestBody monolithe.core_service.dto.MarcarConciliacionRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.marcarRevisionConciliacion(obtenerActor(jwt),idPago,request));
        }

        /** Lista pagos CONFIRMADOS pendientes de imputar y auditados.
         * No da acceso a otras carteras desde el navegador.
         */
        @GetMapping("/finanzas/imputaciones")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> listarImputacionesFinancieras(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue="1") Integer pagina,
                @RequestParam(defaultValue="20") Integer tamano) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.listarImputacionesFinancieras(
                            obtenerActor(jwt),pagina,tamano));
        }

        /** Abono a la cuota o inicial pactada, solo si el pago fue confirmado. */
        @PostMapping("/finanzas/imputaciones")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> aplicarPagoConfirmado(
                @AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody monolithe.core_service.dto.AplicarPagoConfirmadoRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.aplicarPagoConfirmado(obtenerActor(jwt),request));
        }

        /** Anulación lógica, con motivo, sin eliminar el asiento original. */
        @PutMapping("/finanzas/imputaciones/{idAplicacion}/reversion")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> revertirAplicacionPago(
                @AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idAplicacion,
                @Valid @RequestBody monolithe.core_service.dto.RevertirAplicacionPagoRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.revertirAplicacionPago(
                            obtenerActor(jwt),idAplicacion,request));
        }

        /** Solo Finanzas: revisión humana independiente, auditada y sin
         * imputación de saldos; el registrador nunca se autoaprueba.
         */
        @PutMapping("/finanzas/vouchers/cuotas/{idVoucher}/decision")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> revisarVoucherCuota(
                @AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idVoucher,
                @Valid @RequestBody monolithe.core_service.dto.RevisarVoucherCuotaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.revisarVoucherCuota(
                            obtenerActor(jwt),idVoucher,request));
        }

        /** Solo URLs temporales verificadas en Storage privado; sin rutas públicas. */
        @GetMapping("/finanzas/vouchers/cuotas/{idVoucher}/url-firmada")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> leerVoucherCuota(
                @AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idVoucher) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(separacionStorageService.prepararLecturaVoucherCuota(
                            obtenerActor(jwt),idVoucher));
        }

        @GetMapping("/separaciones/vouchers")
        @PreAuthorize("hasAuthority('finance.view')")
        public JsonNode listarVouchersSeparacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(required = false) String estado,
                        @RequestParam(required = false) String busqueda,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano,
                        @RequestParam(required=false) String metodo,
                        @RequestParam(required=false) Long idProyecto,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate desde,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate hasta,
                        @RequestParam(required=false) Long idCuenta) {

                return service.listarVouchersSeparacion(obtenerActor(jwt),estado,busqueda,pagina,tamano,metodo,desde,hasta,idProyecto,idCuenta);
        }

        public record PrepararSubsanacionSeparacionRequest(@jakarta.validation.constraints.NotBlank String tipoMime) {}

        @PostMapping("/separaciones/{idReserva}/comprobantes/{idVoucher}/preparar-subsanacion")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.create')")
        public EnlaceCargaVoucherResponse prepararSubsanacionSeparacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idReserva,
                @PathVariable Long idVoucher,@Valid @RequestBody PrepararSubsanacionSeparacionRequest req) {
            return separacionStorageService.prepararSubsanacionSeparacion(obtenerActor(jwt),idReserva,idVoucher,req.tipoMime());
        }
        @PostMapping("/separaciones/{idReserva}/comprobantes/{idVoucher}/subsanar")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.create')")
        public JsonNode subsanarAbonoSeparacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idReserva,
                @PathVariable Long idVoucher,@Valid @RequestBody monolithe.core_service.dto.SubsanarAbonoSeparacionRequest req) {
            Long actor=obtenerActor(jwt);
            separacionStorageService.verificarSubsanacionSeparacion(actor,idReserva,idVoucher,req);
            return service.subsanarAbonoSeparacion(actor,idReserva,idVoucher,req);
        }

        @GetMapping("/separaciones/{idReserva}/comprobantes")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<JsonNode> listarComprobantesSeparacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idReserva) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.listarComprobantesSeparacion(obtenerActor(jwt),idReserva));
        }

        @GetMapping("/separaciones/{idReserva}/comprobantes/{idVoucher}/url-firmada")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> leerComprobanteSeparacionEspecifico(@AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idReserva,@PathVariable Long idVoucher) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(separacionStorageService.prepararLecturaPorReserva(obtenerActor(jwt),idReserva,idVoucher));
        }

        /** URL de solo lectura y corta duracion para el comprobante de una separacion. */
        @GetMapping("/separaciones/{idReserva}/comprobante/url-firmada")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> leerComprobanteSeparacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idReserva) {

                var enlace = separacionStorageService.prepararLecturaPorReserva(
                                obtenerActor(jwt),
                                idReserva);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(enlace);
        }

        @GetMapping("/separaciones/vouchers/{idVoucher}/url-firmada")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> prepararLecturaVoucher(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idVoucher) {

                var enlace = separacionStorageService.prepararLectura(
                                obtenerActor(jwt),
                                idVoucher);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(enlace);
        }

        @PostMapping("/finanzas/vouchers/cuotas/{idVoucher}/observar")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public JsonNode observarVoucherPortal(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVoucher,
                @Valid @RequestBody CancelarVentaPendienteRequest request) {
            return service.observarVoucherPortal(obtenerActor(jwt),idVoucher,request);
        }

        @PostMapping("/separaciones/vouchers/{idVoucher}/observar")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public JsonNode observarSeparacionIndividual(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVoucher,
                @Valid @RequestBody CancelarVentaPendienteRequest request) {
            return service.observarSeparacionIndividual(obtenerActor(jwt),idVoucher,request);
        }

        @PutMapping("/separaciones/vouchers/{idVoucher}/decision")
        @PreAuthorize("hasAuthority('finance.edit')")
        public JsonNode revisarVoucherSeparacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idVoucher,
                        @Valid @RequestBody RevisarVoucherSeparacionRequest request) {

                return service.revisarVoucherSeparacion(
                                obtenerActor(jwt),
                                idVoucher,
                                request);
        }

        @GetMapping("/prospectos/{idProspecto}/datos-personales")
        @PreAuthorize("hasAuthority('crm.view')")
        public ResponseEntity<JsonNode> datosPersonalesCrm(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idProspecto) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.datosPersonalesCrm(obtenerActor(jwt),idProspecto));
        }

        @PatchMapping("/prospectos/{idProspecto}/datos-personales")
        @PreAuthorize("hasAuthority('crm.edit')")
        public ResponseEntity<JsonNode> corregirDatosPersonalesCrm(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idProspecto,
                @Valid @RequestBody CorregirDatosPersonalesCrmRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.corregirDatosPersonalesCrm(
                            obtenerActor(jwt),idProspecto,request.datos(),request.motivo()));
        }

        @GetMapping("/prospectos/buscar-sin-periodo")
        @PreAuthorize("hasAuthority('crm.view')")
        public ResponseEntity<JsonNode> buscarCarteraSinPeriodo(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(required=false) String consulta,
                @RequestParam(required=false) String etapa,
                @RequestParam(required=false) String origen,
                @RequestParam(required=false) Long idAsesor,
                @RequestParam(required=false) Boolean sinAsignar,
                @RequestParam(defaultValue="TODOS") String categoria,
                @RequestParam(defaultValue="1") Integer pagina,
                @RequestParam(defaultValue="15") Integer tamano,
                @RequestParam(required=false) Long idProyecto) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                    service.buscarCarteraSinPeriodo(obtenerActor(jwt),
                    consulta,etapa,origen,idAsesor,sinAsignar,categoria,pagina,tamano,idProyecto));
        }

        @GetMapping("/operaciones")
        @PreAuthorize("hasAuthority('sales.view')")
        public JsonNode listarOperaciones(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(required = false) String tipo,
                        @RequestParam(required = false) String busqueda,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano) {

                return service.listarOperaciones(
                                obtenerActor(jwt),
                                tipo,
                                busqueda,
                                pagina,
                                tamano);
        }

        /** Expediente del comprador, domicilio, pago y plan financiero: solo lectura. */
        @GetMapping("/ventas/{idVenta}/cronograma")
        @PreAuthorize("hasAuthority('sales.view') or (hasAuthority('ROLE_FINANZAS') and hasAuthority('finance.view') and hasAuthority('financing.view'))")
        public ResponseEntity<JsonNode> cronogramaVenta(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.cronogramaVenta(obtenerActor(jwt),idVenta));
        }

            /** Solo JWT con financing.view y sales.view; procedimientos comprueban cartera. */
        @GetMapping("/financiamiento/cartera")
        @PreAuthorize("hasAuthority('financing.view') and (hasAuthority('sales.view') or (hasAuthority('ROLE_FINANZAS') and hasAuthority('finance.view') and hasAuthority('financing.view')))")
        public ResponseEntity<JsonNode> carteraFinanciera(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue = "PLANES") String vista,
                @RequestParam(defaultValue = "") String busqueda,
                @RequestParam(defaultValue = "1") Integer pagina,
                @RequestParam(defaultValue = "20") Integer tamano,
                @RequestParam(required = true) String desde,
                @RequestParam(required = true) String hastaExclusivo,
                @RequestParam(defaultValue = "") String proyecto,
                @RequestParam(defaultValue = "") String lote,
                @RequestParam(defaultValue = "") String estado,
                @RequestParam(required = false) String fechaTablaDesde,
                @RequestParam(required = false) String fechaTablaHasta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.carteraFinancieraReal(obtenerActor(jwt),vista,busqueda,pagina,tamano,
                            desde,hastaExclusivo,proyecto,lote,estado,fechaTablaDesde,fechaTablaHasta));
        }

        /**
         * Catálogo de políticas de financiamiento - lectura exclusiva de Gerencia.
         * El SQL exige adicionalmente el rol GERENCIA activo y financing.configure.
         * No se habilita aún ningún endpoint de edición/publicación.
         */
        @GetMapping("/financiamiento/configuracion/actual")
        @PreAuthorize("hasAuthority('financing.configure')")
        public ResponseEntity<JsonNode> consultarPoliticasFinanciamiento(
                @AuthenticationPrincipal Jwt jwt) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.consultarPoliticasFinanciamiento(obtenerActor(jwt)));
        }

        /**
         * Condiciones financieras de una operación nueva. La BD valida sales.create,
         * cartera del prospecto y proyecto del lote; una reserva conserva su política.
         */
        @GetMapping("/financiamiento/condiciones-venta")
        @PreAuthorize("hasAuthority('sales.create')")
        public ResponseEntity<JsonNode> condicionesVentaFinanciada(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam Long idProspecto,
                @RequestParam Long idLote) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.condicionesVentaFinanciada(obtenerActor(jwt),idProspecto,idLote));
        }

        /** Pagos reales registrados, CONFIRMADOS o pendientes de revisión. */
        /** Evidencia de venta firmada por Storage, solo para Finanzas. */
        @PostMapping("/finanzas/ventas/{idVenta}/desglose/reiniciar")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> reiniciarDesgloseVenta(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @Valid @RequestBody ReiniciarDesgloseVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.reiniciarDesgloseVenta(
                            obtenerActor(jwt),idVenta,request.motivo()));
        }

        @PostMapping("/finanzas/ventas/{idVenta}/desglose")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> configurarDesgloseVenta(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @Valid @RequestBody ConfigurarDesgloseVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.configurarDesgloseVenta(obtenerActor(jwt),idVenta,request));
        }

        @PutMapping("/finanzas/ventas/desgloses/{idDesglose}/revision")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> revisarDesgloseVenta(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idDesglose,
                @Valid @RequestBody RevisarComprobanteVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.revisarDesgloseVenta(obtenerActor(jwt),idDesglose,request));
        }

        @PostMapping("/finanzas/ventas/desgloses/{idDesglose}/conciliar")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> conciliarDesgloseVenta(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idDesglose,
                @Valid @RequestBody ConciliarDesgloseVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.conciliarDesgloseVenta(obtenerActor(jwt),idDesglose,request));
        }

        @GetMapping("/finanzas/ventas/{idVenta}/comprobantes/{idComprobante}/url-firmada")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> leerComprobanteVentaFinanzas(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @PathVariable Long idComprobante) {
            var enlace=separacionStorageService.prepararLecturaComprobanteVentaFinanzas(
                    obtenerActor(jwt),idVenta,idComprobante);
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(enlace);
        }

        /** Aprobar soporte documental jamás equivale a acreditar fondos. */
        @PutMapping("/finanzas/ventas/{idVenta}/comprobantes/{idComprobante}/revision")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> revisarComprobanteVentaFinanzas(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @PathVariable Long idComprobante,
                @Valid @RequestBody RevisarComprobanteVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                    service.revisarComprobanteVenta(obtenerActor(jwt),idVenta,
                            idComprobante,request.aprobar(),request.motivo()));
        }

        /** Contabilización atómica solo con cuenta real y referencia de banco. */
        @PostMapping("/finanzas/ventas/{idVenta}/conciliar")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> conciliarCobroVenta(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @Valid @RequestBody ConciliarCobroVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                    service.conciliarCobroVenta(obtenerActor(jwt),idVenta,
                            request.idCuentaFinanciera(),request.fechaOperacion(),
                            request.numeroOperacion(),request.observaciones()));
        }

        @PostMapping("/finanzas/ventas/{idVenta}/observaciones/preparar-carga")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<EnlaceCargaVoucherCuotaResponse> prepararEvidenciaObservacion(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @Valid @RequestBody monolithe.core_service.dto.PrepararEvidenciaObservacionRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                separacionStorageService.prepararCargaEvidenciaObservacion(obtenerActor(jwt),idVenta,request));
        }
        @PostMapping("/finanzas/ventas/{idVenta}/observaciones")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> observarCobroVenta(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @Valid @RequestBody monolithe.core_service.dto.ObservarCobroVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.observarCobroVenta(obtenerActor(jwt),idVenta,request));
        }
        @GetMapping("/finanzas/ventas/{idVenta}/observaciones")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> observacionesVenta(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.observacionesVenta(obtenerActor(jwt),idVenta));
        }
        @GetMapping("/finanzas/ventas/{idVenta}/observaciones/{idObservacion}/url-firmada")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> leerEvidenciaObservacion(@AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idVenta,@PathVariable java.util.UUID idObservacion) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                separacionStorageService.prepararLecturaEvidenciaObservacion(obtenerActor(jwt),idVenta,idObservacion));
        }

        public record PrepararSubsanacionComercialRequest(
                @jakarta.validation.constraints.NotNull java.util.UUID idObservacion,
                @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(max=255) String nombreArchivo,
                @jakarta.validation.constraints.NotBlank String tipoMime,
                @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Min(1) @jakarta.validation.constraints.Max(5242880) Long tamanioBytes,
                @jakarta.validation.constraints.Size(max=80) String numeroOperacion,
                @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Long idCuentaFinanciera,
                @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.PastOrPresent java.time.LocalDate fechaOperacion) {}

        @GetMapping("/situaciones-comerciales")
        @PreAuthorize("hasAuthority('crm.view')")
        public ResponseEntity<JsonNode> situacionesComerciales(@AuthenticationPrincipal Jwt jwt) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.situacionesComerciales(obtenerActor(jwt)));
        }

        @GetMapping("/ventas/{idVenta}/subsanaciones")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.create')")
        public ResponseEntity<JsonNode> subsanacionesComerciales(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.subsanacionesComerciales(obtenerActor(jwt),idVenta));
        }
        @PostMapping("/ventas/{idVenta}/subsanaciones/preparar-carga")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.create')")
        public ResponseEntity<EnlaceCargaVoucherCuotaResponse> prepararSubsanacionComercial(@AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idVenta,@Valid @RequestBody PrepararSubsanacionComercialRequest req) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                separacionStorageService.prepararCargaSubsanacionComercial(obtenerActor(jwt),idVenta,req.idObservacion(),req.nombreArchivo(),req.tipoMime(),req.tamanioBytes(),req.numeroOperacion(),req.idCuentaFinanciera(),req.fechaOperacion()));
        }
        @PostMapping("/ventas/subsanaciones/confirmar")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.create')")
        public ResponseEntity<JsonNode> confirmarSubsanacionComercial(@AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody ConfirmarSubsanacionVentaRequest req) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.confirmarSubsanacionComercial(obtenerActor(jwt),req.idCarga()));
        }

        @PostMapping("/finanzas/ventas/{idVenta}/subsanacion/preparar-carga")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<EnlaceCargaVoucherCuotaResponse> prepararSubsanacionVenta(
                @AuthenticationPrincipal Jwt jwt,@PathVariable Long idVenta,
                @Valid @RequestBody PrepararSubsanacionVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                    separacionStorageService.prepararCargaSubsanacionVenta(
                            obtenerActor(jwt),idVenta,request));
        }

        @PostMapping("/finanzas/ventas/subsanacion/confirmar")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> confirmarSubsanacionVenta(
                @AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody ConfirmarSubsanacionVentaRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(
                    service.confirmarSubsanacionVenta(obtenerActor(jwt),request.idCarga()));
        }

        @PostMapping("/finanzas/ventas/cuentas-receptoras")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> crearCuentaReceptora(
                @AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody CrearCuentaReceptoraRequest request) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Se requiere MFA financiero para registrar cuentas.");
        }

        @PostMapping("/finanzas/cuentas-receptoras/no-bancarias")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit')")
        public ResponseEntity<JsonNode> crearCuentaNoBancaria(
                @AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody monolithe.core_service.dto.CrearCuentaNoBancariaRequest request) {
            throw new ResponseStatusException(HttpStatus.FORBIDDEN,"Se requiere MFA financiero para registrar cuentas.");
        }

        @GetMapping("/ventas/cuentas-receptoras")
        @PreAuthorize("hasAuthority('sales.create')")
        public ResponseEntity<JsonNode> cuentasReceptorasComercial(@AuthenticationPrincipal Jwt jwt) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.cuentasReceptorasComercial(obtenerActor(jwt)));
        }

        @GetMapping("/finanzas/ventas/cuentas-receptoras")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> cuentasReceptorasVentaFinanzas(
                @AuthenticationPrincipal Jwt jwt) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.cuentasReceptorasVenta(obtenerActor(jwt)));
        }

        @GetMapping("/cambios-reserva")
        @PreAuthorize("(hasAuthority('sales.view')) and (!hasAuthority('ROLE_FINANZAS') or hasAnyAuthority('ROLE_GERENCIA','ROLE_SUPERVISOR_COMERCIAL','ROLE_ASESOR','ROLE_ASESORIA_LEGAL','ROLE_ADMINISTRADOR'))")
        public ResponseEntity<JsonNode> listarCambiosReserva(@AuthenticationPrincipal Jwt jwt,
                @RequestParam(required = false) Long idProspecto) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.listarCambiosReserva(obtenerActor(jwt),idProspecto));
        }
        @PostMapping("/cambios-reserva")
        @PreAuthorize("hasAuthority('sales.create')")
        public ResponseEntity<JsonNode> solicitarCambioReserva(@AuthenticationPrincipal Jwt jwt,
                @Valid @RequestBody monolithe.core_service.dto.CambioReservaRequest req) {
            return ResponseEntity.ok(service.solicitarCambioReserva(obtenerActor(jwt),req));
        }
        @PostMapping("/cambios-reserva/{idSolicitud}/decision")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<JsonNode> decidirCambioReserva(@AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idSolicitud,@Valid @RequestBody monolithe.core_service.dto.DecisionCambioReservaRequest req) {
            return ResponseEntity.ok(service.decidirCambioReserva(obtenerActor(jwt),idSolicitud,req));
        }
        @GetMapping("/avisos-comerciales")
        @PreAuthorize("hasAuthority('crm.view') or hasAuthority('sales.view') or hasAuthority('finance.view') or hasAuthority('financing.view') or hasAuthority('advisors.view') or hasAuthority('annulments.view')")
        public ResponseEntity<JsonNode> avisosComerciales(@AuthenticationPrincipal Jwt jwt) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.avisosComerciales(obtenerActor(jwt)));
        }

        @GetMapping("/avisos-lecturas")
        @PreAuthorize("hasAuthority('crm.view') or hasAuthority('sales.view') or hasAuthority('finance.view') or hasAuthority('financing.view') or hasAuthority('advisors.view') or hasAuthority('annulments.view')")
        public ResponseEntity<JsonNode> lecturasAvisos(@AuthenticationPrincipal Jwt jwt) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.lecturasAvisos(obtenerActor(jwt)));
        }
        public record LecturasAvisosRequest(@jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Size(max=500) java.util.List<@jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(max=150) String> ids) {}
        @PostMapping("/avisos-lecturas")
        @PreAuthorize("hasAuthority('crm.view') or hasAuthority('sales.view') or hasAuthority('finance.view') or hasAuthority('financing.view') or hasAuthority('advisors.view') or hasAuthority('annulments.view')")
        public ResponseEntity<JsonNode> marcarLecturasAvisos(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody LecturasAvisosRequest req) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.marcarLecturasAvisos(obtenerActor(jwt),req.ids()));
        }

        @GetMapping("/finanzas/separaciones/vencidas-revision")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> reservasVencidasParaRevision(
                @AuthenticationPrincipal Jwt jwt,@RequestParam(required=false) String estado,@RequestParam(required=false) String busqueda,@RequestParam(defaultValue="1") Integer pagina,@RequestParam(defaultValue="15") Integer tamano,
                        @RequestParam(required=false) String metodo,
                        @RequestParam(required=false) Long idProyecto,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate desde,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate hasta,
                        @RequestParam(required=false) Long idCuenta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.reservasVencidasParaRevision(obtenerActor(jwt),estado,busqueda,pagina,tamano,metodo,desde,hasta,idProyecto,idCuenta));
        }

        /** Cobros de venta no verificados por Finanzas: consulta sin efectos contables. */
        @GetMapping("/finanzas/ventas/cobros-pendientes")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> listarCobrosVentaPendientes(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(required = false) String busqueda,
                @RequestParam(defaultValue = "1") Integer pagina,
                @RequestParam(defaultValue = "20") Integer tamano,
                @RequestParam(required=false) Long idProyecto,
                @RequestParam(required=false) String tipoAbono,
                @RequestParam(required=false) String metodo,
                @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate desde,
                @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate hasta,
                        @RequestParam(required=false) Long idCuenta,
                        @RequestParam(defaultValue="TODOS") String vista) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.listarCobrosVentaPendientes(
                            obtenerActor(jwt),busqueda,pagina,tamano,idProyecto,tipoAbono,metodo,desde,hasta,idCuenta,vista));
        }

        @GetMapping("/finanzas/movimientos")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> movimientosFinanzas(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue = "") String busqueda,
                @RequestParam(defaultValue = "1") Integer pagina,
                @RequestParam(defaultValue = "20") Integer tamano) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.movimientosFinancierosReales(obtenerActor(jwt),busqueda,pagina,tamano));
        }


        @GetMapping("/finanzas/historial-cobros")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> historialCobros(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue = "") String busqueda,
                @RequestParam(defaultValue = "TODOS") String concepto,
                @RequestParam(defaultValue = "TODOS") String estado,
                @RequestParam(required = false) String desde,
                @RequestParam(required = false) String hasta,
                @RequestParam(defaultValue = "") String proyecto,
                @RequestParam(defaultValue = "PEN") String moneda,
                @RequestParam(defaultValue = "1") Integer pagina,
                @RequestParam(defaultValue = "20") Integer tamano,
                @RequestParam(defaultValue="TODOS") String metodo,
                @RequestParam(required=false) Long idCuenta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.historialCobros(obtenerActor(jwt),busqueda,concepto,estado,desde,hasta,proyecto,moneda,pagina,tamano,metodo,idCuenta));
        }

        @GetMapping("/finanzas/historial-financiero")
        @PreAuthorize("hasAuthority('finance.view')")
        public ResponseEntity<JsonNode> historialFinanciero(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue = "") String busqueda,
                @RequestParam(defaultValue = "TODOS") String concepto,
                @RequestParam(defaultValue = "TODOS") String estado,
                @RequestParam(required = false) String desde,
                @RequestParam(required = false) String hasta,
                @RequestParam(defaultValue = "") String proyecto,
                @RequestParam(defaultValue = "PEN") String moneda,
                @RequestParam(defaultValue = "1") Integer pagina,
                @RequestParam(defaultValue = "20") Integer tamano,
                @RequestParam(defaultValue="TODOS") String metodo,
                @RequestParam(required=false) Long idCuenta,
                @RequestParam(defaultValue="TODOS") String direccion,
                @RequestParam(defaultValue="false") boolean periodo) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.historialFinanciero(obtenerActor(jwt),busqueda,concepto,estado,desde,hasta,proyecto,moneda,pagina,tamano,metodo,idCuenta,direccion,periodo));
        }

    /** Alerta dinámica de cuotas: sin información fuera de la cartera del JWT. */
        @GetMapping("/financiamiento/alertas")
        @PreAuthorize("hasAuthority('sales.view') or (hasAuthority('ROLE_FINANZAS') and hasAuthority('finance.view') and hasAuthority('financing.view'))")
        public ResponseEntity<JsonNode> alertasCuotas(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue = "TODAS") String tipo,
                @RequestParam(defaultValue = "1") Integer pagina,
                @RequestParam(defaultValue = "20") Integer tamano) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.alertasCuotas(obtenerActor(jwt), tipo, pagina, tamano));
        }

        /** Posible causal de tres cuotas consecutivas; solo revisión sin resolver contrato. */
        @GetMapping("/financiamiento/clausula-resolutoria/revision")
        @PreAuthorize("hasAuthority('sales.view') and ("
                + "hasAuthority('sales.legal.review') or "
                + "hasAuthority('sales.annul') or "
                + "hasAuthority('financing.approve'))")
        public ResponseEntity<JsonNode> revisarTresCuotasConsecutivas(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue="1") Integer pagina,
                @RequestParam(defaultValue="20") Integer tamano) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.revisarTresCuotasConsecutivas(
                            obtenerActor(jwt),pagina,tamano));
        }

        /** Operación explícita para avisos internos; NO envía correo. */
        @PostMapping("/financiamiento/alertas/portal/preparar")
        @PreAuthorize("hasAuthority('financing.approve')")
        public ResponseEntity<JsonNode> prepararAvisosCuotasPortal(
                @AuthenticationPrincipal Jwt jwt,
                @RequestParam(defaultValue = "100") Integer limite) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.prepararAvisosCuotasPortal(obtenerActor(jwt), limite));
        }

        /** Saldo registrado por venta: aplicaciones confirmadas, no comprobantes pendientes. */
        @GetMapping("/ventas/{idVenta}/saldo")
        @PreAuthorize("hasAuthority('sales.view') or (hasAuthority('ROLE_FINANZAS') and hasAuthority('finance.view') and hasAuthority('financing.view'))")
        public ResponseEntity<JsonNode> saldoVenta(
                @AuthenticationPrincipal Jwt jwt, @PathVariable Long idVenta) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.saldoVenta(obtenerActor(jwt), idVenta));
        }

        /** Consolidado por cliente titular, únicamente de ventas visibles al usuario. */
        @GetMapping("/clientes/{idCliente}/saldo")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<JsonNode> saldoCliente(
                @AuthenticationPrincipal Jwt jwt, @PathVariable Long idCliente) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                    .body(service.saldoCliente(obtenerActor(jwt), idCliente));
        }

        @GetMapping("/ventas/{idVenta}/detalle")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<JsonNode> detalleVenta(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idVenta) {
                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(service.detalleVenta(obtenerActor(jwt), idVenta));
        }

        /** Firma temporal cada archivo, sin exponer el bucket ni permitir descargas públicas. */
        @GetMapping("/ventas/{idVenta}/comprobantes/{idComprobante}/url-firmada")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<EnlaceLecturaVoucherResponse> visualizarComprobanteVenta(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idVenta,
                        @PathVariable Long idComprobante) {
                var enlace = separacionStorageService.prepararLecturaComprobanteVenta(
                                obtenerActor(jwt), idVenta, idComprobante);
                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(enlace);
        }

        /** Exportación de cartera de ventas: validación JWT y SQL, nunca datos globales sin rol. */
        @GetMapping("/ventas/exportacion")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.export')")
        public ResponseEntity<JsonNode> exportarVentas(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "100") Integer tamano) {
                return ResponseEntity.ok()
                        .cacheControl(CacheControl.noStore())
                        .body(service.listarVentasParaExportacion(
                                obtenerActor(jwt), pagina, tamano));
        }

        /** Exportacion paginada y exclusiva de separaciones. Permisos tambien verificados en BD. */
        @GetMapping("/separaciones/exportacion")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.export')")
        public ResponseEntity<JsonNode> exportarSeparaciones(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "100") Integer tamano) {
                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(service.listarSeparacionesParaExportacion(
                                                obtenerActor(jwt), pagina, tamano));
        }

        @PostMapping("/ventas/{idVenta}/rechazar-finanzas")
        @PreAuthorize("hasAuthority('finance.view') and hasAuthority('finance.edit') and hasAuthority('sales.scope_all')")
        public JsonNode rechazarVentaPendienteFinanzas(@AuthenticationPrincipal Jwt jwt,
                @PathVariable Long idVenta,@Valid @RequestBody CancelarVentaPendienteRequest request) {
            return service.rechazarVentaPendienteFinanzas(obtenerActor(jwt),idVenta,request);
        }

        @PostMapping("/ventas/{idVenta}/cancelar")
        @PreAuthorize("hasAuthority('sales.reject')")
        public JsonNode cancelarVentaPendiente(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idVenta,
                        @Valid @RequestBody CancelarVentaPendienteRequest request) {

                return service.cancelarVentaPendiente(
                                obtenerActor(jwt),
                                idVenta,
                                request);
        }

        @PostMapping("/contratos/{idContrato}/evidencias")
        @ResponseStatus(HttpStatus.CREATED)
        @PreAuthorize("hasAuthority('sales.edit')")
        public JsonNode registrarEvidenciaContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato,
                        @Valid @RequestBody RegistrarEvidenciaContratoRequest request) {

                Long actor = obtenerActor(jwt);

                JsonNode resultado = service.registrarEvidenciaContrato(
                                actor, idContrato, request);

                if (!resultado.path("success").asBoolean(false)) {
                        return resultado;
                }

                try {
                        JsonNode pendientes = service.listarPdfReemplazosPendientes(
                                        actor, idContrato);

                        if (pendientes.isArray()) {
                                for (JsonNode pendiente : pendientes) {

                                        Long idReemplazo = pendiente
                                                        .path("idReemplazo").asLong(0L);

                                        String claveAnterior = pendiente
                                                        .path("claveAnterior").asString("");

                                        if (idReemplazo <= 0 || claveAnterior.isBlank()) {
                                                log.warn(
                                                                "Referencia de limpieza invalida para contrato {}",
                                                                idContrato);
                                                continue;
                                        }

                                        try {
                                                storageService.eliminarPdfAnterior(
                                                                idContrato, claveAnterior);

                                                service.marcarPdfReemplazoEliminado(
                                                                actor, idContrato, idReemplazo);

                                        }

                                        catch (Exception ex) {
                                                log.warn(
                                                                "Limpieza documental pendiente. Contrato {}, reemplazo {}",
                                                                idContrato, idReemplazo);
                                        }

                                }

                        }

                }

                catch (Exception ex) {
                        log.error(
                                        "Error consultando limpieza documental del contrato {}",
                                        idContrato,
                                        ex);
                }

                return resultado;
        }

        @PostMapping("/contratos/{idContrato}/anexos")
        @PreAuthorize("hasAuthority('sales.edit')")
        public JsonNode registrarAnexoContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato,
                        @Valid @RequestBody RegistrarAnexoContratoRequest request) {

                return storageService.registrarAnexoVerificado(
                                obtenerActor(jwt),
                                idContrato,
                                request.tipoAnexo(),
                                request.claveArchivo(),
                                request.nombreOriginal());
        }

        @PostMapping("/contratos/{idContrato}/anexos/preparar-carga")
        @PreAuthorize("hasAuthority('sales.edit')")
        public CrmContratoStorageService.EnlaceCargaPdf prepararCargaAnexoContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato,
                        @Valid @RequestBody PrepararCargaAnexoRequest request) {

                return storageService.prepararCargaAnexo(
                                obtenerActor(jwt),
                                idContrato,
                                request.tipoAnexo());
        }

        @PostMapping("/contratos/{idContrato}/evidencias/preparar-carga")
        @PreAuthorize("hasAuthority('sales.edit')")
        public CrmContratoStorageService.EnlaceCargaPdf prepararCargaContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato) {

                return storageService.prepararCarga(
                                obtenerActor(jwt),
                                idContrato);
        }

        @PostMapping("/contratos/{idContrato}/evidencias/reintentar-limpieza")
        @PreAuthorize("hasAuthority('sales.edit')")
        public java.util.Map<String, Integer> reintentarLimpiezaPdf(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato) {

                Long actor = obtenerActor(jwt);

                JsonNode pendientes;

                try {
                        pendientes = service.listarPdfReemplazosPendientes(
                                        actor, idContrato);
                }

                catch (Exception ex) {
                        log.error(
                                        "Error consultando reemplazos del contrato {}",
                                        idContrato, ex);
                        throw ex;
                }

                if (!pendientes.isArray()) {
                        throw new ResponseStatusException(
                                        HttpStatus.BAD_GATEWAY,
                                        "Respuesta de limpieza invalida.");
                }

                int eliminados = 0;
                int fallidos = 0;

                for (JsonNode pendiente : pendientes) {

                        Long idReemplazo = pendiente
                                        .path("idReemplazo").asLong(0L);

                        String claveAnterior = pendiente
                                        .path("claveAnterior").asString("");

                        if (idReemplazo <= 0 || claveAnterior.isBlank()) {
                                fallidos++;
                                log.error(
                                                "Referencia de limpieza invalida. Contrato {}",
                                                idContrato);
                                continue;
                        }

                        try {
                                storageService.eliminarPdfAnterior(
                                                idContrato, claveAnterior);

                                service.marcarPdfReemplazoEliminado(
                                                actor, idContrato, idReemplazo);

                                eliminados++;

                        }

                        catch (Exception ex) {
                                fallidos++;
                                log.error(
                                                "Error eliminando PDF anterior. Contrato {}, reemplazo {}",
                                                idContrato, idReemplazo, ex);
                        }

                }

                return java.util.Map.of(
                                "eliminados", eliminados,
                                "fallidos", fallidos);
        }

        @GetMapping("/contratos/{idContrato}/anexos")
        @PreAuthorize("(hasAuthority('sales.view')) and (!hasAuthority('ROLE_FINANZAS') or hasAnyAuthority('ROLE_GERENCIA','ROLE_SUPERVISOR_COMERCIAL','ROLE_ASESOR','ROLE_ASESORIA_LEGAL','ROLE_ADMINISTRADOR'))")
        public JsonNode listarAnexosContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato) {

                return service.listarAnexosContrato(
                                obtenerActor(jwt),
                                idContrato);
        }

        @GetMapping("/contratos/{idContrato}/publicacion-portal")
        @PreAuthorize("(hasAuthority('sales.view')) and (!hasAuthority('ROLE_FINANZAS') or hasAnyAuthority('ROLE_GERENCIA','ROLE_SUPERVISOR_COMERCIAL','ROLE_ASESOR','ROLE_ASESORIA_LEGAL','ROLE_ADMINISTRADOR'))")
        public JsonNode documentosPortal(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idContrato) {
                return service.documentosPortal(obtenerActor(jwt),idContrato);
        }

        @PostMapping("/contratos/{idContrato}/publicacion-portal")
        @PreAuthorize("hasAuthority('sales.view') and hasAuthority('sales.edit') and hasAuthority('sales.contract_scope_all')")
        public JsonNode publicarDocumentoPortal(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idContrato,
                @Valid @RequestBody PublicacionPortalRequest request) {
                return service.publicarDocumentoPortal(obtenerActor(jwt),idContrato,request.tipo(),
                        request.idDocumento(),request.publicar(),request.motivo());
        }

        public record PublicacionPortalRequest(
                @jakarta.validation.constraints.NotBlank String tipo,
                @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Long idDocumento,
                @jakarta.validation.constraints.NotNull Boolean publicar,
                @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min=5,max=500) String motivo) {}

        @GetMapping("/contratos/documentacion")
        @PreAuthorize("(hasAuthority('sales.view')) and (!hasAuthority('ROLE_FINANZAS') or hasAnyAuthority('ROLE_GERENCIA','ROLE_SUPERVISOR_COMERCIAL','ROLE_ASESOR','ROLE_ASESORIA_LEGAL','ROLE_ADMINISTRADOR'))")
        public JsonNode listarContratosDocumentacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(required = false) String busqueda,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano) {

                return service.listarContratosDocumentacion(
                                obtenerActor(jwt),
                                busqueda,
                                pagina,
                                tamano);
        }

        @GetMapping("/contratos/pendientes")
        @PreAuthorize("(hasAuthority('sales.view')) and (!hasAuthority('ROLE_FINANZAS') or hasAnyAuthority('ROLE_GERENCIA','ROLE_SUPERVISOR_COMERCIAL','ROLE_ASESOR','ROLE_ASESORIA_LEGAL','ROLE_ADMINISTRADOR'))")
        public JsonNode listarContratosPendientes(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(required = false) String busqueda,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano) {

                return service.listarContratosPendientes(
                                obtenerActor(jwt),
                                busqueda,
                                pagina,
                                tamano);
        }

        @PostMapping("/contratos/{idContrato}/pdf-aprobado/preparar-lectura")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<CrmContratoStorageService.EnlaceLecturaPdf> prepararLecturaContratoAprobado(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato) {

                var enlace = storageService.prepararLecturaAprobado(
                                obtenerActor(jwt),
                                idContrato);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(enlace);
        }

        @PostMapping("/contratos/{idContrato}/aprobar-firma")
        @PreAuthorize("hasAuthority('sales.approve')")
        public JsonNode aprobarFirmaContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato,
                        @Valid @RequestBody ConfirmarFirmaContratoRequest request) {

                return service.aprobarFirmaContrato(
                                obtenerActor(jwt),
                                idContrato,
                                request);
        }

        @PostMapping("/contratos/{idContrato}/anexos/{idAnexo}/preparar-lectura")
        @PreAuthorize("hasAuthority('sales.view')")
        public ResponseEntity<CrmContratoStorageService.EnlaceLecturaAnexo> prepararLecturaAnexoContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato,
                        @PathVariable Long idAnexo) {

                var enlace = storageService.prepararLecturaAnexo(
                                obtenerActor(jwt),
                                idContrato,
                                idAnexo);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(enlace);
        }

        @PostMapping("/contratos/{idContrato}/evidencias/{idContratoArchivo}/preparar-lectura")
        @PreAuthorize("hasAuthority('sales.approve')")
        public ResponseEntity<CrmContratoStorageService.EnlaceLecturaPdf> prepararLecturaContrato(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idContrato,
                        @PathVariable Long idContratoArchivo) {

                var enlace = storageService.prepararLectura(
                                obtenerActor(jwt),
                                idContrato,
                                idContratoArchivo);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(enlace);
        }

        public record ConciliarPagoSeparacionRequest(
                        @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Long idCuentaFinanciera,

                        @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Long idCategoria) {
        }

        public record PrepararCargaAnexoRequest(
                        @jakarta.validation.constraints.NotBlank String tipoAnexo) {
        }

        public record RegistrarAnexoContratoRequest(

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Pattern(regexp = "PLANO_LOTE|MEMORIA_DESCRIPTIVA") String tipoAnexo,

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(max = 512) String claveArchivo,

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(max = 255) String nombreOriginal) {
        }

        @PostMapping("/anulaciones/{idSolicitud}/evidencias-legales/preparar-carga")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.approve')")
        public ResponseEntity<CrmContratoStorageService.EnlaceCargaPdf> prepararCargaEvidenciaLegal(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idSolicitud,
                        @RequestParam(defaultValue="application/pdf") String mime) {

                var enlace = anulacionStorageService.prepararCarga(
                                obtenerActor(jwt),
                                idSolicitud,mime);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(enlace);
        }

        @PostMapping("/anulaciones/{idSolicitud}/evidencias-legales")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.approve')")
        public ResponseEntity<JsonNode> registrarEvidenciaLegal(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idSolicitud,
                        @Valid @RequestBody RegistrarEvidenciaLegalRequest request) {

                JsonNode resultado = anulacionStorageService.registrarEvidenciaLegalVerificada(
                                obtenerActor(jwt),
                                idSolicitud,
                                request.tipoDocumento(),
                                request.claveArchivo(),
                                request.nombreOriginal());

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(resultado);
        }

        public record RegistrarEvidenciaLegalRequest(

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Pattern(regexp = "INFORME_LEGAL|ACUERDO_RESOLUCION|CARTA_NOTARIAL|OTRO_SUSTENTO|SUSTENTO_CIERRE|COMPROBANTE_DEVOLUCION") String tipoDocumento,

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(max = 320) String claveArchivo,

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(max = 240) String nombreOriginal) {
        }

        @PostMapping("/anulaciones/{idSolicitud}/evidencias-legales/{idEvidencia}/eliminar")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.approve')")
        public ResponseEntity<JsonNode> eliminarEvidenciaAnulacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idSolicitud,@PathVariable Long idEvidencia) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(anulacionStorageService.eliminarEvidencia(obtenerActor(jwt),idSolicitud,idEvidencia));
        }

        @GetMapping("/anulaciones/{idSolicitud}/evidencias-legales")
        @PreAuthorize("hasAuthority('annulments.view') and hasAnyAuthority('annulments.approve','annulments.review_legal','annulments.review_finance')")
        public ResponseEntity<JsonNode> listarEvidenciasLegales(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idSolicitud) {

                JsonNode resultado = service.listarEvidenciasLegales(
                                obtenerActor(jwt), idSolicitud);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(resultado);
        }

        @PostMapping("/anulaciones/{idSolicitud}/evidencias-legales/{idEvidencia}/preparar-lectura")
        @PreAuthorize("hasAuthority('annulments.view') and hasAnyAuthority('annulments.approve','annulments.review_legal','annulments.review_finance')")
        public ResponseEntity<CrmAnulacionStorageService.EnlaceLecturaEvidenciaLegal> prepararLecturaEvidenciaLegal(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idSolicitud,
                        @PathVariable Long idEvidencia) {

                var resultado = anulacionStorageService.prepararLectura(
                                obtenerActor(jwt), idSolicitud, idEvidencia);

                return ResponseEntity.ok()
                                .cacheControl(CacheControl.noStore())
                                .body(resultado);
        }

        @GetMapping("/anulaciones/revision-legal/pendientes")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.review_legal')")
        public JsonNode listarCasosRevisionLegal(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano) {

                return service.listarCasosRevisionLegal(
                                obtenerActor(jwt), pagina, tamano);
        }

        @PostMapping("/anulaciones/{idSolicitud}/revision-legal")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.review_legal')")
        public JsonNode registrarRevisionLegal(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idSolicitud,
                        @Valid @RequestBody DictamenLegalRequest request) {

                return service.registrarRevisionLegal(
                                obtenerActor(jwt),
                                idSolicitud,
                                request.versionEsperada(),
                                request.resultado(),
                                request.sustento(),
                                request.idEvidencia());
        }

        public record DictamenLegalRequest(
                        @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Integer versionEsperada,

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Pattern(regexp = "CONFORME|OBSERVADA|NO_PROCEDE") String resultado,

                        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min = 40, max = 2000) String sustento,

                        @jakarta.validation.constraints.Positive Long idEvidencia) {
        }

        // ===== CRM: solicitudes de anulación y revisiones independientes =====
        @PostMapping("/anulaciones/solicitudes")
        @ResponseStatus(HttpStatus.CREATED)
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.create')")
        public JsonNode solicitarAnulacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @Valid @RequestBody SolicitarAnulacionRequest request) {

                return service.solicitarAnulacion(
                                obtenerActor(jwt), request.tipoOperacion(),
                                request.idOperacion(), request.categoriaMotivo(),
                                request.motivo());
        }

        @GetMapping("/anulaciones/solicitudes")
        @PreAuthorize("hasAuthority('annulments.view')")
        public ResponseEntity<JsonNode> listarSolicitudesAnulacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(required = false) String tipo,
                        @RequestParam(required = false) String estado,
                        @RequestParam(required = false) String busqueda,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano,
                        @RequestParam(required=false) String proyecto,
                        @RequestParam(required=false) String origen,
                        @RequestParam(required=false) String categoria,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate desde,
                        @RequestParam(required=false) @org.springframework.format.annotation.DateTimeFormat(iso=org.springframework.format.annotation.DateTimeFormat.ISO.DATE) java.time.LocalDate hasta) {

                return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                                .body(service.listarSolicitudesAnulacion(
                                                obtenerActor(jwt), tipo, estado,
                                                busqueda, pagina, tamano,proyecto,origen,categoria,desde,hasta));
        }

        @GetMapping("/anulaciones/historial")
        @PreAuthorize("hasAuthority('annulments.view')")
        public ResponseEntity<JsonNode> listarHistorialAnulaciones(
                        @AuthenticationPrincipal Jwt jwt,
                        @RequestParam(required = false) String tipo,
                        @RequestParam(required = false) Long idOperacion,
                        @RequestParam(defaultValue = "1") Integer pagina,
                        @RequestParam(defaultValue = "20") Integer tamano) {

                return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                                .body(service.listarHistorialAnulaciones(
                                                obtenerActor(jwt), tipo, idOperacion,
                                                pagina, tamano));
        }

        @PostMapping("/anulaciones/solicitudes/{idSolicitud}/decision")
        @PreAuthorize("hasAuthority('annulments.view') and hasAnyAuthority('annulments.approve','annulments.reject')")
        public ResponseEntity<JsonNode> decidirSolicitudAnulacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idSolicitud,
                        @Valid @RequestBody DecisionAnulacionRequest request) {

                return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                                .body(service.decidirSolicitudAnulacion(
                                                obtenerActor(jwt), idSolicitud,
                                                request.versionEsperada(), request.accion(),
                                                request.justificacion()));
        }

        @GetMapping("/anulaciones/solicitudes/{idSolicitud}/cuentas-egreso")
        @PreAuthorize("hasAuthority('annulments.view') and hasAnyAuthority('annulments.review_finance','annulments.approve')")
        public ResponseEntity<JsonNode> cuentasEgresoAnulacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idSolicitud) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.cuentasEgresoAnulacion(obtenerActor(jwt),idSolicitud));
        }

        @PostMapping("/anulaciones/solicitudes/{idSolicitud}/finalizar")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.approve')")
        public ResponseEntity<JsonNode> finalizarAnulacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idSolicitud,
                @Valid @RequestBody FinalizarAnulacionRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.finalizarAnulacion(obtenerActor(jwt),idSolicitud,request.versionEsperada(),request.sustento(),request.idEvidenciaCierre(),request.idEvidenciaPago(),request.idCuenta(),request.fecha(),request.referencia(),request.mecanismo(),Boolean.TRUE.equals(request.liberarLote()),Boolean.TRUE.equals(request.confirmarEgreso())));
        }
        public record FinalizarAnulacionRequest(
            @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Integer versionEsperada,
            @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min=20,max=2000) String sustento,
            @jakarta.validation.constraints.Positive Long idEvidenciaCierre,
            @jakarta.validation.constraints.Positive Long idEvidenciaPago,
            @jakarta.validation.constraints.Positive Long idCuenta,
            java.time.LocalDate fecha,
            @jakarta.validation.constraints.Size(max=100) String referencia,
            @jakarta.validation.constraints.Pattern(regexp="MUTUO_DISENSO|RESOLUCION_JUDICIAL|REQUERIMIENTO_NOTARIAL|CLAUSULA_RESOLUTORIA|CANCELACION_COMERCIAL|CADUCIDAD_SEPARACION") String mecanismo,
            Boolean liberarLote,Boolean confirmarEgreso) {}

        @PostMapping("/anulaciones/solicitudes/{idSolicitud}/regularizacion")
        @PreAuthorize("hasAuthority('annulments.view') and hasAnyAuthority('annulments.approve','annulments.review_legal','annulments.review_finance')")
        public ResponseEntity<JsonNode> regularizarAnulacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idSolicitud,
                @Valid @RequestBody RegularizacionAnulacionRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.regularizarAnulacion(obtenerActor(jwt),idSolicitud,request.versionEsperada(),request.accion(),request.sustento(),request.idEvidencia(),request.idCuenta(),request.fecha(),request.referencia(),request.mecanismo(),Boolean.TRUE.equals(request.liberarLote())));
        }
        public record RegularizacionAnulacionRequest(
          @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Integer versionEsperada,
          @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Pattern(regexp="LEGAL|AUTORIZAR|LIQUIDAR|CERRAR|REABRIR") String accion,
          @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min=40,max=2000) String sustento,
          @jakarta.validation.constraints.Positive Long idEvidencia,
          @jakarta.validation.constraints.Positive Long idCuenta,
          java.time.LocalDate fecha,
          @jakarta.validation.constraints.Size(max=100) String referencia,
          @jakarta.validation.constraints.Pattern(regexp="MUTUO_DISENSO|RESOLUCION_JUDICIAL|REQUERIMIENTO_NOTARIAL|CLAUSULA_RESOLUTORIA|CANCELACION_COMERCIAL|CADUCIDAD_SEPARACION") String mecanismo,
          Boolean liberarLote) {}

        @PostMapping("/anulaciones/solicitudes/{idSolicitud}/liquidacion")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.review_finance')")
        public ResponseEntity<JsonNode> proponerLiquidacionAnulacion(
                @AuthenticationPrincipal Jwt jwt, @PathVariable Long idSolicitud,
                @Valid @RequestBody PropuestaLiquidacionAnulacionRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.proponerLiquidacionAnulacion(
                obtenerActor(jwt),idSolicitud,request.versionEsperada(),request.devolucion(),request.retencion(),request.sustento()));
        }

        public record PropuestaLiquidacionAnulacionRequest(
            @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Integer versionEsperada,
            @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.DecimalMin("0") @jakarta.validation.constraints.Digits(integer=14,fraction=2) java.math.BigDecimal devolucion,
            @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.DecimalMin("0") @jakarta.validation.constraints.Digits(integer=14,fraction=2) java.math.BigDecimal retencion,
            @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min=40,max=2000) String sustento) {}

        @PostMapping("/anulaciones/solicitudes/{idSolicitud}/evaluacion-financiera")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.review_finance')")
        public ResponseEntity<JsonNode> enviarEvaluacionFinancieraAnulacion(
                @AuthenticationPrincipal Jwt jwt, @PathVariable Long idSolicitud,
                @Valid @RequestBody EvaluacionFinancieraAnulacionRequest request) {
            return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.enviarEvaluacionFinancieraAnulacion(
                obtenerActor(jwt),idSolicitud,request.versionEsperada(),request.resultado(),request.devolucion(),request.retencion(),request.sustento()));
        }
        public record EvaluacionFinancieraAnulacionRequest(
            @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Integer versionEsperada,
            @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Pattern(regexp="CONFORME|OBSERVADA|NO_PROCEDE") String resultado,
            @jakarta.validation.constraints.DecimalMin("0") @jakarta.validation.constraints.Digits(integer=14,fraction=2) java.math.BigDecimal devolucion,
            @jakarta.validation.constraints.DecimalMin("0") @jakarta.validation.constraints.Digits(integer=14,fraction=2) java.math.BigDecimal retencion,
            @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min=40,max=2000) String sustento) {}

        @PostMapping("/anulaciones/solicitudes/{idSolicitud}/revision-financiera")
        @PreAuthorize("hasAuthority('annulments.view') and hasAuthority('annulments.review_finance')")
        public ResponseEntity<JsonNode> registrarRevisionFinancieraAnulacion(
                        @AuthenticationPrincipal Jwt jwt,
                        @PathVariable Long idSolicitud,
                        @Valid @RequestBody RevisionFinancieraAnulacionRequest request) {

                return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                                .body(service.registrarRevisionFinancieraAnulacion(
                                                obtenerActor(jwt), idSolicitud,
                                                request.versionEsperada(), request.resultado(),
                                                request.sustento()));
        }

        public record SolicitarAnulacionRequest(
                        @jakarta.validation.constraints.NotBlank
                        @jakarta.validation.constraints.Pattern(regexp = "VENTA|SEPARACION")
                        String tipoOperacion,

                        @jakarta.validation.constraints.NotNull
                        @jakarta.validation.constraints.Positive
                        Long idOperacion,

                        @jakarta.validation.constraints.NotBlank
                        @jakarta.validation.constraints.Pattern(
                                        regexp = "DESISTIMIENTO_CLIENTE|MUTUO_ACUERDO|ERROR_COMERCIAL|INCUMPLIMIENTO|OTRO")
                        String categoriaMotivo,

                        @jakarta.validation.constraints.NotBlank
                        @jakarta.validation.constraints.Size(min = 20, max = 2000)
                        String motivo) {
        }

        public record DecisionAnulacionRequest(
                        @jakarta.validation.constraints.NotNull
                        @jakarta.validation.constraints.Positive
                        Integer versionEsperada,

                        @jakarta.validation.constraints.NotBlank
                        @jakarta.validation.constraints.Pattern(
                                        regexp = "INICIAR_REVISION|DERIVAR_FINANZAS|DERIVAR_LEGAL|APROBAR|RECHAZAR|EJECUTAR")
                        String accion,

                        @jakarta.validation.constraints.NotBlank
                        @jakarta.validation.constraints.Size(min = 20, max = 2000)
                        String justificacion) {
        }

        public record RevisionFinancieraAnulacionRequest(
                        @jakarta.validation.constraints.NotNull
                        @jakarta.validation.constraints.Positive
                        Integer versionEsperada,

                        @jakarta.validation.constraints.NotBlank
                        @jakarta.validation.constraints.Pattern(
                                        regexp = "CONFORME|OBSERVADA|NO_PROCEDE")
                        String resultado,

                        @jakarta.validation.constraints.NotBlank
                        @jakarta.validation.constraints.Size(min = 40, max = 2000)
                        String sustento) {
        }

        private static Long obtenerActor(Jwt jwt) {

                if (jwt == null || jwt.getSubject() == null) {
                        throw new ResponseStatusException(
                                        HttpStatus.UNAUTHORIZED,
                                        "Sesion JWT requerida.");
                }

                try {
                        Long idActor = Long.valueOf(jwt.getSubject());

                        if (idActor <= 0) {
                                throw new NumberFormatException();
                        }

                        return idActor;

                }

                catch (NumberFormatException ex) {
                        throw new ResponseStatusException(
                                        HttpStatus.UNAUTHORIZED,
                                        "Identidad de usuario invalida.");
                }

        }

}
