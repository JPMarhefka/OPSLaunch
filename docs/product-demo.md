# A shot in OPSLaunch

## Read the result

**Total** is the large number on Launch. It shows the estimated distance from the tee to where the ball stops. **Carry**, the smaller yardage, ends where the ball first touches the ground. The difference is the modeled bounce and rollout.

<p align="center">
  <img src="media/launch-readout-116.gif" alt="Live OPSLaunch 7-iron shot with ball speed and club speed in Processing, followed by 187.2 yards total, 165.2 yards carry, and 3,735 rpm spin." width="390">
</p>
<p align="center">The build 116 iPhone recording shows the speeds first, then the completed 7-iron result with estimated distances, apex, and vertical launch. The sequence is shortened for playback.</p>

**Apex** is the modeled peak height. **Vertical Launch** is the estimated starting angle. Both can vary between shots.

Ball speed, club speed, smash factor, and estimated spin appear as the radar data allows. The confidence dots alongside each reading indicate how much evidence supports it. User Mode uses the selected club and the radar’s Support 3 ball-speed reading to estimate flight when the shot qualifies.

## Try a range before you connect a monitor

1. Open **Settings** and enable **Developer Mode**.
2. From **Launch**, open full-screen **Range View**. In **Range Controls**, choose **Warm-Up**, **Target Practice**, or **Challenge Range**.
3. Select a camera and tap **Test Shot**. This uses a simulated trajectory. **Landing** keeps the ball in view through rollout. **Follow** pauses on the stopped ball for about a second and then returns to the tee.

<p align="center">
  <img src="media/target-practice-overhead-116.png" alt="The Target Practice overhead camera shows five numbered targets alongside the last shot’s Total and Carry." width="655">
</p>
<p align="center">The overhead camera shows all five Target Practice greens and their yardages.</p>

### Watch a Challenge Range shot

<p align="center">
  <img src="media/challenge-range-live-116.gif" alt="A live 7-iron shot in Challenge Range follows the orange tracer toward the island green, with Total above Carry." width="655">
</p>
<p align="center">In this live 7-iron shot, the ball lands in the water beside the island green.</p>

## Save a live practice session

With the OPS243 and the integrated ESP32 on the OPS243 Wi-Fi board powered,
open **Device**, select the monitor, and wait for **Ready**. Select a club on
**Launch** and take a shot. In **Shots**, filter by session or club, open a
shot to review it, and use **Change Club** to correct an assignment. Under
**More**, export selected shots as CSV or use **Bag Distances** to compare
clubs.

If the radar shows **Attention**, try reconnecting. If reconnecting doesn’t work, restart the radar and connect again. Use **Device → Share Support Diagnostics** to include recent radar events in a support report.

With a Developer Mode validation session active, open **Range Controls** and tap **Add Pending #…** for the numbered attempt. Tap **Take photo** and review it in landscape. Choose **Use photo**, then **Save reference** to attach it to the attempt. You can also tap **Import photo** to use an existing image. Under **Developer Mode Validation**, tap **Set Up** to start a session or **Manage** to review an active session.

### Review a saved shot

Open a shot in **Shots** to see its flight metrics, then scroll to see how its carry compares with other shots for that club. These iPhone screenshots show a synthetic Driver session in build 115.

<p align="center">
  <img src="media/driver-demo-shot-detail-115.jpg" alt="Driver Shot Detail showing 266.7 yd Total, 234.3 yd Carry, and 12.0 degrees of vertical launch" width="280">
  <img src="media/driver-demo-club-summary-115.jpg" alt="Driver Shot Detail scrolled to Club Carry and Club Summary, showing an average carry of 238.7 yd across three synthetic shots" width="280">
</p>

### Compare club distances

<p align="center">
  <img src="media/bag-distances-scroll-recording-indicator-removed.gif" alt="On-device Bag Distances scroll showing average carry readings from Driver through wedges" width="300">
</p>
<p align="center">Scroll through the bag to compare average carry by club.</p>

[Project overview](../README.md) · [Set up the monitor](firmware-first-flash.md) · [Release notes](release-notes.md)
