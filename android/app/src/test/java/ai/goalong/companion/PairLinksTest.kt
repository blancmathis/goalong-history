package ai.goalong.companion

import ai.goalong.companion.data.HostPolicy
import ai.goalong.companion.data.PairLinks
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PairLinksTest {
    @Test fun parsesTheQrLink() {
        val link = PairLinks.parse("goalong-link://pair?v=1&host=100.101.102.103&port=47731&code=ABCDEFGH&mac=MacBook%20de%20Mathis")
        assertNotNull(link)
        assertEquals("100.101.102.103", link!!.host)
        assertEquals(47731, link.port)
        assertEquals("ABCDEFGH", link.code)
        assertEquals("MacBook de Mathis", link.macName)
    }

    @Test fun acceptsDashedOrLowercaseCodeAndDefaultPort() {
        val link = PairLinks.parse("goalong-link://pair?host=100.64.0.1&code=abcd-efgh")
        assertEquals("ABCDEFGH", link?.code)
        assertEquals(PairLinks.DEFAULT_PORT, link?.port)
    }

    @Test fun refusesOtherLinks() {
        assertNull(PairLinks.parse("https://pair?host=100.101.102.103&code=ABCDEFGH"))
        assertNull(PairLinks.parse("goalong-link://pair?v=2&host=100.101.102.103&code=ABCDEFGH"))
        assertNull("Wi-Fi local refusé en v1", PairLinks.parse("goalong-link://pair?host=192.168.1.10&code=ABCDEFGH"))
        assertNull("code avec 0 et O", PairLinks.parse("goalong-link://pair?host=100.101.102.103&code=ABCD0OGH"))
        assertNull(PairLinks.parse("goalong-link://pair?host=100.101.102.103&code=ABC"))
        assertNull(PairLinks.parse("goalong-link://pair?host=100.101.102.103&port=99999&code=ABCDEFGH"))
        assertNull(PairLinks.parse("pas un lien"))
    }

    @Test fun emulatorHostOnlyInDebug() {
        val raw = "goalong-link://pair?host=10.0.2.2&code=ABCDEFGH"
        assertNull(PairLinks.parse(raw, allowDevHosts = false))
        assertNotNull(PairLinks.parse(raw, allowDevHosts = true))
    }

    @Test fun tailscaleRange() {
        assertTrue(HostPolicy.isAllowed("100.64.0.0", false))
        assertTrue(HostPolicy.isAllowed("100.127.255.255", false))
        assertFalse(HostPolicy.isAllowed("100.63.255.255", false))
        assertFalse(HostPolicy.isAllowed("100.128.0.1", false))
        assertFalse(HostPolicy.isAllowed("mac.tail1234.ts.net", false))
        assertFalse(HostPolicy.isAllowed("100.101.102.256", false))
    }

    @Test fun manualEntry() {
        val ok = PairLinks.manual(" 100.101.102.103:47731 ", "abcd efgh").getOrThrow()
        assertEquals("100.101.102.103", ok.host)
        assertEquals("ABCDEFGH", ok.code)
        assertTrue(PairLinks.manual("100.101.102.103", "ABCD").isFailure)
        assertTrue(PairLinks.manual("8.8.8.8", "ABCDEFGH").isFailure)
        assertEquals("ABCD-EFGH", PairLinks.displayCode("ABCDEFGH"))
    }

    @Test fun manualPortMustBeInRange() {
        for (address in listOf("100.64.0.1:99999", "100.64.0.1:0", "100.64.0.1:-1", "100.64.0.1:abc")) {
            val result = PairLinks.manual(address, "ABCD-EFGH")
            assertEquals(address, "Port invalide.", result.exceptionOrNull()?.message)
        }
        assertEquals(47732, PairLinks.manual("100.64.0.1:47732", "ABCD-EFGH").getOrThrow().port)
    }

    @Test fun hostOctetsAreAsciiDigitsWithoutLeadingZero() {
        assertEquals(true, HostPolicy.isAllowed("100.64.0.1", false))
        assertEquals(false, HostPolicy.isAllowed("100.064.0.1", false))
        assertEquals(false, HostPolicy.isAllowed("100.٦٤.0.1", false))
        assertEquals(false, HostPolicy.isAllowed("0100.64.0.1", false))
        assertEquals(true, HostPolicy.isTailscale("100.127.255.255"))
        assertEquals(false, HostPolicy.isTailscale("127.0.0.1"))
    }

    // T-c1 P : lien « Wi-Fi ».
    @Test fun parsesTheWifiLinkWithItsFingerprint() {
        val tls = "AB".repeat(32)
        val link = PairLinks.parse("goalong-link://pair?v=1&host=192.168.1.20&port=47735&code=ABCDEFGH&mac=Mac&tls=$tls")
        assertEquals("192.168.1.20", link?.host)
        assertEquals(47735, link?.port)
        assertEquals("ab".repeat(32), link?.tls)
        assertNull(PairLinks.parse("goalong-link://pair?host=100.101.102.103&code=ABCDEFGH")?.tls)
    }

    @Test fun aPrivateAddressNeedsAValidFingerprint() {
        val tls = "ab".repeat(32)
        assertNull(PairLinks.parse("goalong-link://pair?host=192.168.1.20&port=47735&code=ABCDEFGH"))
        assertNull(PairLinks.parse("goalong-link://pair?host=192.168.1.20&code=ABCDEFGH&tls=abc"))
        assertNull(PairLinks.parse("goalong-link://pair?host=192.168.1.20&code=ABCDEFGH&tls="))
        assertNull(PairLinks.parse("goalong-link://pair?host=100.101.102.103&code=ABCDEFGH&tls=$tls"))
        assertNull(PairLinks.parse("goalong-link://pair?host=8.8.8.8&code=ABCDEFGH&tls=$tls"))
        assertNull(PairLinks.parse("goalong-link://pair?host=127.0.0.1&code=ABCDEFGH&tls=$tls"))
        assertNotNull(PairLinks.parse("goalong-link://pair?host=127.0.0.1&code=ABCDEFGH&tls=$tls", allowDevHosts = true))
        assertTrue(PairLinks.manual("192.168.1.20", "ABCDEFGH").isFailure)
    }

    @Test fun privateLanRanges() {
        for (ip in listOf("10.0.0.1", "172.16.0.1", "172.31.255.1", "192.168.1.20")) assertTrue(ip, HostPolicy.isPrivateLan(ip))
        for (ip in listOf("172.15.0.1", "172.32.0.1", "192.169.0.1", "100.64.0.1", "127.0.0.1", "8.8.8.8", "192.168.01.1")) {
            assertFalse(ip, HostPolicy.isPrivateLan(ip))
        }
    }
}
