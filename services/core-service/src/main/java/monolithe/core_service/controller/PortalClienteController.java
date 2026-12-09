package monolithe.core_service.controller;

import lombok.RequiredArgsConstructor;
import monolithe.core_service.service.PortalClienteService;
import monolithe.core_service.service.PortalDocumentoStorageService;
import monolithe.core_service.service.CrmSeparacionStorageService;
import monolithe.core_service.dto.PortalPrepararVoucherRequest;
import monolithe.core_service.dto.EnlaceCargaVoucherCuotaResponse;
import monolithe.core_service.dto.RegistrarVoucherCuotaPendienteRequest;
import jakarta.validation.Valid;
import org.springframework.http.CacheControl;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.JsonNode;

/**
 * Portal aislado del Backoffice: no recibe ID de usuario, venta o cliente.
 * Toda consulta utiliza identidad JWT verificada y scoping SQL.
 */
@RestController
@RequestMapping("/api/core/portal-cliente")
@RequiredArgsConstructor
public class PortalClienteController {
    private final PortalClienteService service;
    private final CrmSeparacionStorageService storageService;
    private final PortalDocumentoStorageService documentosStorage;

    @GetMapping("/liquidaciones-anulacion")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> liquidacionesAnulacion(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.liquidacionesAnulacionPrivadas(obtenerActor(jwt)));
    }

    /** 5.4.5: lista publicada, sin claves de archivos ni enlaces firmados. */
    @GetMapping("/documentos")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> documentos(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.documentosPrivados(obtenerActor(jwt)));
    }

    /** Solo después de revalidar titularidad, publicación y objeto en Storage. */
    @GetMapping("/documentos/{tipo}/{idDocumento}/url-firmada")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<PortalDocumentoStorageService.EnlaceLecturaPortal> enlaceDocumento(
            @AuthenticationPrincipal Jwt jwt,
            @PathVariable String tipo,@PathVariable Long idDocumento) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(documentosStorage.firmarLectura(obtenerActor(jwt),tipo,idDocumento));
    }

    /** Alertas privadas calculadas, sin notificaciones de otros módulos. */
    @GetMapping("/alertas")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> alertas(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.alertasPrivadas(obtenerActor(jwt)));
    }

    /** 5.4.4: comprobantes y cuotas propias, sin nombres ni rutas de Storage. */
    public record SubsanacionDatosVoucherRequest(@jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Positive Long idCuenta,
            @jakarta.validation.constraints.NotNull java.time.LocalDate fechaOperacion,
            @jakarta.validation.constraints.Size(max=100) String numeroOperacion,java.util.UUID idCarga) {}

    public record PrepararEvidenciaSubsanacionRequest(
        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(max=255) String nombreArchivo,
        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Pattern(regexp="application/pdf|image/jpeg|image/png|image/webp") String tipoMime,
        @jakarta.validation.constraints.NotNull @jakarta.validation.constraints.Min(1) @jakarta.validation.constraints.Max(5242880) Long tamanioBytes) {}
    @PostMapping("/vouchers/{idVoucher}/preparar-subsanacion")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<EnlaceCargaVoucherCuotaResponse> prepararSubsanacion(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVoucher,
            @Valid @RequestBody PrepararEvidenciaSubsanacionRequest request) {
        var info=service.prepararEvidenciaSubsanacion(obtenerActor(jwt),idVoucher,request.nombreArchivo(),request.tipoMime(),request.tamanioBytes());
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(storageService.firmarCargaPortal(info,request.tipoMime()));
    }
    @PostMapping("/vouchers/{idVoucher}/subsanar-datos")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> subsanarDatosVoucher(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVoucher,
            @Valid @RequestBody SubsanacionDatosVoucherRequest request) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.subsanarVoucherPrivado(obtenerActor(jwt),idVoucher,request.idCuenta(),request.fechaOperacion(),request.numeroOperacion(),request.idCarga()));
    }

    public record EnlaceVoucherPortal(String urlLectura,String nombreArchivo,String tipoMime,int expiresInSeconds) {}
    @GetMapping("/vouchers/{idVoucher}/url-firmada")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<EnlaceVoucherPortal> enlaceVoucher(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idVoucher) {
        var enlace=storageService.firmarLecturaPortal(service.autorizarVoucherPrivado(obtenerActor(jwt),idVoucher,null));
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new EnlaceVoucherPortal(enlace.urlDescarga(),enlace.nombreArchivo(),enlace.tipoMime(),enlace.expiresInSeconds()));
    }
    @GetMapping("/amortizaciones/evidencias/{idCarga}/url-firmada")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<EnlaceVoucherPortal> enlacePrepago(@AuthenticationPrincipal Jwt jwt,@PathVariable java.util.UUID idCarga) {
        var enlace=storageService.firmarLecturaPortal(service.autorizarVoucherPrivado(obtenerActor(jwt),null,idCarga));
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(new EnlaceVoucherPortal(enlace.urlDescarga(),enlace.nombreArchivo(),enlace.tipoMime(),enlace.expiresInSeconds()));
    }
    @GetMapping("/vouchers")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> vouchers(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.vouchersPrivados(obtenerActor(jwt)));
    }

    /** Prepara un archivo privado después de la autorización SQL de la venta. */
    @PostMapping("/vouchers/preparar-carga")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<EnlaceCargaVoucherCuotaResponse> prepararVoucher(
            @AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody PortalPrepararVoucherRequest request) {
        JsonNode preautorizacion = service.prepararVoucherPrivado(
                obtenerActor(jwt),request);
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(storageService.firmarCargaPortal(preautorizacion,request.tipoMime()));
    }

    /** No confirma dinero: registra pago REGISTRADO y voucher PENDIENTE. */
    @PostMapping("/vouchers/registrar")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> registrarVoucher(
            @AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody RegistrarVoucherCuotaPendienteRequest request,
            @org.springframework.web.bind.annotation.RequestParam String destino) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.registrarVoucherPrivado(
                        obtenerActor(jwt),request.idCarga(),destino));
    }

    /** 5.4.3: cuotas, saldos y aplicaciones confirmadas de compras propias. */
    @GetMapping("/cronograma")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> cronograma(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.cronogramaPrivado(obtenerActor(jwt)));
    }

    /** Expediente inmobiliario y contratos: solo metadatos de ventas propias. */
    @GetMapping("/lotes-contratos")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> lotesContratos(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.lotesContratosPrivados(obtenerActor(jwt)));
    }

    @GetMapping("/proyectos/{idProyecto}/plano")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> plano(@AuthenticationPrincipal Jwt jwt,@PathVariable Long idProyecto) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.planoPrivado(obtenerActor(jwt),idProyecto));
    }

    @GetMapping("/resumen")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> resumen(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
                .body(service.resumenPrivado(obtenerActor(jwt)));
    }

    public record TicketRequest(@jakarta.validation.constraints.Positive Long idVenta,
        @jakarta.validation.constraints.NotNull java.util.UUID idPeticion,
        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Pattern(regexp="PAGOS|CRONOGRAMA|DOCUMENTOS|LOTE|ACCESO|ERROR|OTRO") String categoria,
        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min=5,max=120) String asunto,
        @jakarta.validation.constraints.NotBlank @jakarta.validation.constraints.Size(min=20,max=2000) String descripcion,
        @jakarta.validation.constraints.Size(max=1398130) String evidencia) {}
    @GetMapping("/asesores")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> asesores(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.asesoresPrivados(obtenerActor(jwt)));
    }
    @GetMapping("/soporte")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> soporte(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.soportePrivado(obtenerActor(jwt)));
    }
    @PostMapping("/soporte")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> crearTicket(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody TicketRequest r) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.crearTicket(obtenerActor(jwt),r.idVenta(),r.idPeticion(),r.categoria(),r.asunto(),r.descripcion(),r.evidencia()));
    }

    @GetMapping("/soporte/{id}/evidencia")
    @PreAuthorize("hasAuthority('ROLE_CLIENTE')")
    public ResponseEntity<JsonNode> evidenciaSoporte(@AuthenticationPrincipal Jwt jwt,@PathVariable Long id) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.evidenciaCliente(obtenerActor(jwt),id));
    }

    static long obtenerActor(Jwt jwt) {
        if (jwt == null || jwt.getSubject() == null) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "La sesión del cliente no está disponible.");
        }
        final long actor;
        try {
            actor = Long.parseLong(jwt.getSubject());
            if (actor <= 0) throw new NumberFormatException();
        } catch (NumberFormatException ex) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,
                    "Identidad de sesión inválida.");
        }
        return actor;
    }
}
