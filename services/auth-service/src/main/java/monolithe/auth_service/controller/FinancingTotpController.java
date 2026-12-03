package monolithe.auth_service.controller;

import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Positive;
import jakarta.validation.constraints.NotNull;
import monolithe.auth_service.service.FinancingTotpService;
import org.springframework.http.CacheControl;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

import java.util.Map;
import java.util.UUID;

/** El código TOTP autoriza una propuesta específica; publicar exige un segundo endpoint transaccional. */
@RestController
@RequestMapping("/api/auth/financing-mfa")
public class FinancingTotpController {
    private final FinancingTotpService service;
    public FinancingTotpController(FinancingTotpService service) { this.service=service; }

    public record Inicio(@NotBlank String contrasenaActual) {}
    public record CodigoCorreo(@NotBlank @Pattern(regexp="[0-9]{6}") String codigo) {}
    public record CodigoTotp(@NotBlank @Pattern(regexp="[0-9]{6}") String codigo) {}
    public record Revocacion(@NotBlank @Pattern(regexp="[0-9]{6}") String codigoEmail,
                             @NotBlank @Pattern(regexp="[0-9]{6}") String codigoTotp) {}
    public record Recuperacion(@NotBlank @Pattern(regexp="[0-9]{6}") String codigoEmail,
                               @NotBlank @Pattern(regexp="[A-Fa-f0-9]{32}") String codigoRecuperacion) {}
    public record Ensayo(
        @NotBlank @Pattern(regexp="[0-9]{6}") String codigo,
        @NotNull @Positive Integer versionEsperada,
        @NotNull Map<String,Object> borrador
    ) {}
    public record Autorizacion(
        @NotBlank @Pattern(regexp="[0-9]{6}") String codigo,
        @Positive Integer versionEsperada,
        @NotNull Map<String,Object> borrador,
        @NotNull UUID nonce
    ) {}

    @GetMapping("/status")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,Object>> estado(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore()).body(service.estado(jwt));
    }

    @PostMapping("/start")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,String>> iniciar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody Inicio req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.iniciar(jwt,req.contrasenaActual()));
    }

    @PostMapping("/enroll")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,String>> enrolar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody CodigoCorreo req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.enrolar(jwt,req.codigo()));
    }

    @PostMapping("/cancel-enrollment")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,String>> descartarEnrolamiento(@AuthenticationPrincipal Jwt jwt) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.descartarEnrolamiento(jwt));
    }

    @PostMapping("/confirm")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,Object>> confirmar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody CodigoTotp req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.confirmar(jwt,req.codigo()));
    }

    /** Verifica TOTP y vínculo con hash real sin autorizar ni publicar cambios. */
    @PostMapping("/rehearse")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,Object>> ensayar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody Ensayo req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.ensayarAutorizacion(jwt,req.codigo(),req.versionEsperada(),req.borrador()));
    }

    @PostMapping("/authorize")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,Object>> autorizar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody Autorizacion req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.autorizar(jwt,req.codigo(),req.versionEsperada(),req.borrador(),req.nonce()));
    }

    public record GestionCuenta(
        @NotBlank @Pattern(regexp="[0-9]{6}") String codigo,
        @NotBlank @Pattern(regexp="ALTA|BAJA|REACTIVAR|EDITAR") String accion,
        @Positive Long idCuenta,
        @Pattern(regexp="BANCO|CAJA|BILLETERA_DIGITAL") String tipo,
        @jakarta.validation.constraints.Size(max=120) String nombre,
        @jakarta.validation.constraints.Size(max=120) String entidad,
        @jakarta.validation.constraints.Size(max=180) String titular,
        @jakarta.validation.constraints.Size(max=80) String numero,
        @jakarta.validation.constraints.Size(max=40) String cci,
        @Pattern(regexp="PEN|USD") String moneda,
        @jakarta.validation.constraints.Size(max=80) String revision
    ) {}

    @PostMapping("/cuentas-receptoras")
    @PreAuthorize("hasAuthority('financing.configure') and hasAuthority('finance.view') and hasAuthority('finance.edit')")
    public ResponseEntity<String> gestionarCuenta(@AuthenticationPrincipal Jwt jwt,@Valid @RequestBody GestionCuenta req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
          .contentType(org.springframework.http.MediaType.APPLICATION_JSON)
          .body(service.gestionarCuentaReceptora(jwt,req.codigo(),req.accion(),req.idCuenta(),req.tipo(),req.nombre(),req.entidad(),req.titular(),req.numero(),req.cci(),req.moneda(),req.revision()));
    }

    @PostMapping("/revoke")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,String>> revocar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody Revocacion req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.revocar(jwt,req.codigoEmail(),req.codigoTotp()));
    }

    @PostMapping("/recover")
    @PreAuthorize("hasAuthority('financing.configure')")
    public ResponseEntity<Map<String,String>> recuperar(@AuthenticationPrincipal Jwt jwt,
            @Valid @RequestBody Recuperacion req) {
        return ResponseEntity.ok().cacheControl(CacheControl.noStore())
            .body(service.recuperar(jwt,req.codigoEmail(),req.codigoRecuperacion()));
    }
}
