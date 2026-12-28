using System.Net;
using Hyprbeam.Core;

namespace Hyprbeam.Tests;

[TestClass]
public class WakeOnLanTests {
  [TestMethod]
  public void MakesAPacketForEachCard() {
    var packets = WakeOnLan.Packets("02:00:00:00:00:0a nonsense 02:00:00:00:00 02:00:00:00:00:00:00:01 02:00:00:00:00:0b");
    Assert.HasCount(2, packets);
    Assert.HasCount(102, packets[0]);
    CollectionAssert.AreEqual(new byte[] { 255, 255, 255, 255, 255, 255, 2, 0, 0, 0, 0, 10, 2, 0 }, packets[0][..14]);
    CollectionAssert.AreEqual(new byte[] { 2, 0, 0, 0, 0, 11 }, packets[1][^6..]);
    foreach (var nothing in new[] { null, "", " " }) Assert.IsEmpty(WakeOnLan.Packets(nothing));
  }

  [TestMethod]
  public void ReachesTheWholeNetwork() {
    Assert.AreEqual(IPAddress.Parse("192.168.1.255"), WakeOnLan.Broadcast(IPAddress.Parse("192.168.1.10"), IPAddress.Parse("255.255.255.0")));
    Assert.AreEqual(IPAddress.Parse("10.0.3.255"), WakeOnLan.Broadcast(IPAddress.Parse("10.0.1.7"), IPAddress.Parse("255.255.252.0")));
  }
}
