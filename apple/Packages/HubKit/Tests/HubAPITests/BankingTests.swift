import Foundation
import HubCore
import HubFixtures
import Testing

@testable import HubAPI

@Suite("Bank accounts (§41)")
struct BankingTests {
    @Test("The page decodes: connections, balances or none, the consent's days, the alerts")
    func page() throws {
        let page = try Fixtures.decode(BankingPage.self, from: "banking")
        #expect(page.provider == "enable_banking" && page.consentDays == 90 && page.lastSync != nil)
        #expect(page.connections.count == 2 && page.alerts.count == 2)
        let ca = page.connections[0]
        #expect(ca.bank == "Crédit Agricole Normandie" && ca.status == .authorized && ca.daysLeft == 89 && !ca.expiringSoon && ca.isAuthorized)
        #expect(ca.accounts.map(\.ibanTail) == ["0123", "0456"])
        #expect(ca.accounts[0].balance?.amount == 2314.27 && ca.accounts[0].balance?.currency == "EUR" && ca.accounts[0].balance?.kind == "booked")
        let bourso = page.connections[1]
        #expect(bourso.expiringSoon && bourso.daysLeft == 5 && bourso.accounts[0].balance == nil)
        #expect(page.alerts[0].kind == .balanceBelow && page.alerts[0].amount == 500 && page.alerts[0].currency == "EUR" && page.alerts[0].account == "Compte courant" && page.alerts[0].fired == 1)
        #expect(page.alerts[1].kind == .incomingTransfer && page.alerts[1].amount == nil && page.alerts[1].match == "salaire" && page.alerts[1].lastFired == nil)
    }

    @Test("A value from a later hub reads as unknown, never as a failure")
    func lenient() throws {
        let json = """
            {"provider": "other", "connections": [{"id": "bank_1", "bank": "X", "country": "FR", "status": "frozen",
             "accounts": [{"id": "a", "name": "A", "balance": {"amount": 1, "currency": "EUR", "kind": "odd", "at": "not a date"}}, {"name": "no id"}]}, 3],
             "alerts": [{"id": "ba_1", "kind": "weather", "amount": "many"}], "last_sync": null}
            """
        let page = try HubJSON.decode(BankingPage.self, from: Data(json.utf8))
        #expect(page.connections.count == 1 && page.connections[0].status == .unknown && !page.connections[0].isAuthorized)
        #expect(page.connections[0].accounts.count == 1 && page.connections[0].accounts[0].balance?.at == nil)
        #expect(page.alerts[0].kind == .unknown && page.alerts[0].amount == nil && page.consentDays == 90)
        let flow = try HubJSON.decode(BankFlowResponse.self, from: Data(#"{"flow": {"id": "bf_1", "status": "paused"}}"#.utf8)).flow
        #expect(flow.status == .unknown && flow.status.isOver && flow.authorizeURL == nil)
    }

    @Test("Routes, and the callback the session waits on")
    func routes() throws {
        #expect(Routes.Banking.page().routeDescription == "GET /banking")
        let banks = Routes.Banking.banks(country: "FR", query: "crédit")
        #expect(banks.routeDescription == "GET /banking/banks" && query(banks)["country"] == "FR" && query(banks)["q"] == "crédit")
        let connect = Routes.Banking.connect(BankConnectStart(bank: "Qonto", country: "FR", psuType: "business", renews: "bank_1"))
        #expect(connect.routeDescription == "POST /banking/connections")
        #expect(bodyObject(connect.body) as NSDictionary == ["bank": "Qonto", "country": "FR", "psu_type": "business", "renews": "bank_1"] as NSDictionary)
        #expect(Routes.Banking.flow("bf_1").routeDescription == "GET /banking/flows/bf_1")
        #expect(Routes.Banking.cancelFlow("bf_1").routeDescription == "DELETE /banking/flows/bf_1")
        #expect(Routes.Banking.refresh("bank_1").routeDescription == "POST /banking/connections/bank_1/refresh")
        #expect(Routes.Banking.disconnect("bank_1").routeDescription == "DELETE /banking/connections/bank_1")
        #expect(Routes.Banking.removeAlert("ba_1").routeDescription == "DELETE /banking/alerts/ba_1")
        #expect(HubFeature(rootPath: "/banking") == .banking)

        #expect(BankConsent.callbackHost(pairedHost: "Hub.Example.com:8443") == "hub.example.com")
        let back = URL(string: "https://hub.example.com/lineup/settings/banking?flow=bf_12")!
        #expect(try BankConsent.flowID(from: back, host: "hub.example.com") == "bf_12")
        #expect(throws: BankConsent.CallbackError.wrongAddress) {
            try BankConsent.flowID(from: URL(string: "https://evil.example/lineup/settings/banking?flow=bf_12")!, host: "hub.example.com")
        }
        #expect(throws: BankConsent.CallbackError.noFlow) {
            try BankConsent.flowID(from: URL(string: "https://hub.example.com/lineup/settings/banking")!, host: "hub.example.com")
        }
    }

    @Test("The demo searches its banks, gives a consent by the second read, refreshes, disconnects and removes an alert")
    func mock() async throws {
        let client = fixedMock()
        let page = try await client.send(Routes.Banking.page())
        #expect(page.connections.count == 2 && page.alerts.count == 2)
        let banks = try await client.send(Routes.Banking.banks(country: "fr", query: "credit")).banks
        #expect(banks.map(\.name) == ["Crédit Agricole Normandie"] && banks[0].asksCustomerKind)
        let flow = try await client.send(Routes.Banking.connect(BankConnectStart(bank: "Qonto", country: "FR", psuType: "business"))).flow
        #expect(flow.status == .waiting && flow.authorizeURL != nil)
        let first = try await client.send(Routes.Banking.flow(flow.id)).flow
        #expect(first.status == .waiting)
        let second = try await client.send(Routes.Banking.flow(flow.id)).flow
        #expect(second.status == .done && second.connection?.bank == "Qonto" && second.connection?.accounts.first?.ibanTail == "4567")
        let refreshed = try await client.send(Routes.Banking.refresh("bank_1a2b3c4d")).connection
        #expect(refreshed.accounts.first?.balance?.at != nil)
        _ = try await client.send(Routes.Banking.disconnect("bank_5e6f7a8b"))
        _ = try await client.send(Routes.Banking.removeAlert("ba_0a1b2c3d"))
        let after = try await client.send(Routes.Banking.page())
        #expect(after.connections.map(\.bank) == ["Crédit Agricole Normandie", "Qonto"] && after.alerts.map(\.id) == ["ba_4e5f6a7b"])
    }
}
