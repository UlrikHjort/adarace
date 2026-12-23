--  AdaRace: a driving simulator in Ada
--  Copyright (c) 2026 Ulrik Hørlyk Hjort
--  SPDX-License-Identifier: MIT
--
with Ada.Command_Line;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Exceptions;
with Ada.Numerics.Elementary_Functions;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Interfaces.C;
with System;

with Gdk.Event;
with Gdk;
with Gdk.Frame_Clock;
with Gdk.Types;
with Gdk.Types.Keysyms;
with Glib;
with Glib.Main;
with Gtk.Adjustment;
with Gtk.Box;
with Gtk.Button;
with Gtk.Combo_Box;
with Gtk.Combo_Box_Text;
with Gtk.Css_Provider;
with Gtk.Enums;
with Gtk.GEntry;
with Gtk.Grid;
with Gtk.Label;
with Gtk.Main;
with Gtk.Overlay;
with Gtk.Scale;
with Gtk.Style_Context;
with Gtk.Style_Provider;
with Gtk.Widget;
with Gtk.Window;
with Gdk.Screen;

with Audio;
with Codriver;
with Controls;
with Controls_Panel;
with Car_Model;
with GL;
with GL_Area;
with Hud;
with Hud_Layer;
with Career;
with Championship;
with Rally;
with Records_Panel;
with Main_Menu;
with Net;
with Recorder;
with Replay;
with Renderer;
with School;
with Sections;
with Scenery;
with Session;
with Sim_Loop;
with Telemetry;
with Track;
with Vehicle;
with Wheel;

package body App is

   use Glib;
   use Ada.Strings.Unbounded;
   use Main_Menu;
   use type Gdk.Types.Gdk_Key_Type;
   use type Renderer.Camera_Kind;
   use type Session.Mode_Kind;
   use type Session.Weather_Kind;
   use type Net.Role;

   Window : Gtk.Window.Gtk_Window;
   Area   : GL_Area.Gtk_GL_Area;
   Pause_Box : Gtk.Box.Gtk_Box;

   Keys    : Sim_Loop.Keys;

   In_Menu : Boolean := True;
   Ready   : Boolean := False;   --  GL is up
   Shown_Track : Natural := 0;   --  the track behind the menu
   Pending_Track : Natural := 0;
   Is_Fullscreen : Boolean := False;
   Show_Panels : Boolean := True;
   Last_Frame_T : Long_Float := 0.0;
   procedure Set_Frame_Sync (W : Gdk.Gdk_Window; On : Gboolean)
     with Import, Convention => C, External_Name => "gdk_x11_window_set_frame_sync_enabled";

   Rally_Auto : Boolean := False;
   Replay_From : Natural := 0;
   Shot_At_Table : Boolean := False;
   Rally_Wait : Natural := 0;
   Want_Record : Boolean := False;   --  F9: done where the picture is ready
   Record_At, Record_For : Float := 0.0;  --  automated: from when, how long

   Fps_Smooth : Float := 60.0;
   Late_20, Late_34 : Natural := 0;   --  frames over 20 ms, over 34 ms
   Worst_Frame : Float := 0.0;
   Volume : Float := 0.8;

   Message : Unbounded_String;
   Message_Until : Long_Float := 0.0;

   Last_Gear : Integer := 0;
   Last_Lights : Natural := 0;
   Was_Out : Boolean := True;
   Last_Impact : Float := 0.0;

   --  Automated check: start at once, write a picture after some frames and quit
   Shot_File : Unbounded_String;
   Shot_Frame : Natural := 0;
   Frame_Count : Natural := 0;
   Time_Scene, Time_All : Long_Float := 0.0;
   Profile : Boolean := False;
   Wheel_Shown : Boolean := False;
   Started_At : Long_Float := 0.0;

   function Env (N : String) return String is
     (if Ada.Environment_Variables.Exists (N) then Ada.Environment_Variables.Value (N) else "");

   procedure Say (S : String; Seconds : Long_Float := 3.0) is
   begin
      Message := To_Unbounded_String (S);
      Message_Until := Sim_Loop.Now + Seconds;
   end Say;

   function Ordinal (N : Positive) return String is
      Img : constant String := N'Image;
      Num : constant String := Img (Img'First + 1 .. Img'Last);
   begin
      return Num & (if N mod 100 in 11 .. 13 then "th"
                    else (case N mod 10 is when 1 => "st", when 2 => "nd", when 3 => "rd",
                                            when others => "th"));
   end Ordinal;

   --  "This felt wrong": numbered in the telemetry, for telling about it later
   procedure Mark_Moment is
      N : constant Positive := Telemetry.Mark;
      Img : constant String := N'Image;
   begin
      Say ("Mark" & Img & " noted", 2.0);
   end Mark_Moment;

   ---------------------------------------------------------------------------
   --  Remembered choices, in ~/.adaracerc
   ---------------------------------------------------------------------------

   ---------------------------------------------------------------------------
   --  Sessions
   ---------------------------------------------------------------------------

   procedure Apply_Time is
   begin
      Options.Day := Renderer.Time_Of_Day'Val (Integer (Combo_Time.Get_Active));
   end Apply_Time;

   --  Everything for a track: the data, the meshes, the map
   procedure Show_Track (T : Track.Track_Id) is
   begin
      Area.Make_Current;
      --  Quiet while it is built: the window cannot tell the sound anything
      --  meanwhile, so it would hold the last note (the next frame restores it)
      declare
         Hush : Audio.Params;
      begin
         Hush.Master := 0.0;
         Hush.Load := 0.0;
         Audio.Set (Hush);
      end;
      Track.Load (T);
      Scenery.Build;
      Renderer.New_Track;
      Hud.Set_Track_Map;
      Shown_Track := T;
      List_Sections;
   end Show_Track;

   procedure Start_Demo is
      S : Session.Settings;
   begin
      Sim_Loop.Halt;
      if Shown_Track /= Chosen_Track then
         Show_Track (Chosen_Track);
      end if;
      S.Mode := Session.Demo;
      S.Kind := Chosen_Car;
      S.Weather := Session.Weather_Kind'Val (Integer (Combo_Weather.Get_Active));
      S.Season := Session.Season_Kind'Val (Integer (Combo_Season.Get_Active));
      S.Opponents := 3;
      S.AI_Skill := 0.93;
      Session.Start (S);
      Sim_Loop.Pause (False);
      Sim_Loop.Resume;
      Options.Ghost := False;
   end Start_Demo;

   --  Joining: looking for the host from the menu until it gives the race
   Joining : Boolean := False;
   Join_Wait : Natural := 0;
   Join_Track, Join_Laps, Join_Minutes : Natural := 0;

   function Drive_Track return Track.Track_Id is
     (if Joining_Mode and then Join_Track > 0 then Track.Track_Id (Join_Track)
      elsif In_School then School.Circuit (Lesson_Chosen)
      elsif In_Rally then Rally.Current_Road
      elsif In_Season then Championship.Current_Road
      else Chosen_Track);

   procedure Begin_Drive;

   --  Online, from the menu: the host opens and drives; the guest first finds the host
   procedure Begin_Online is
   begin
      if Hosting then
         Net.Open (Net.Host);
      elsif Joining_Mode and then Join_Track = 0 then
         Net.Open (Net.Guest, Host_Entry.Get_Text);
         if Net.Current_Role = Net.Off then
            Status.Set_Text ("Cannot reach " & Host_Entry.Get_Text);
         else
            Joining := True;
            Status.Set_Text ("Looking for the host at " & Host_Entry.Get_Text & " ...");
         end if;
      end if;
   end Begin_Online;

   procedure Begin_From_Menu;

   procedure Begin_Drive is
      S : Session.Settings;
      Skill : constant Float :=
        (case Integer (Combo_Skill.Get_Active) is
            when 0 => 0.80, when 1 => 0.87, when 2 => 0.93, when others => 0.98);
   begin
      --  A new rally from the menu; from one stage to the next it goes on
      if In_Rally and then In_Menu then
         Rally.Begin_Rally (Skill);
      elsif not In_Rally then
         Rally.Active := False;
      end if;
      if In_Career and then In_Menu then
         Career.Load;
         Championship.Begin_Season
           (Natural (Combo_Opp.Get_Active) + 2,
            Championship.Road_Array (Career.Roads (Career.Reached)));
      elsif In_Season and then In_Menu then
         Championship.Begin_Season (Natural (Combo_Opp.Get_Active) + 2);
      elsif not In_Season then
         Championship.Active := False;
      end if;
      Store_Knobs;
      Save_Choices;
      Replay.Clear;
      Sim_Loop.Halt;
      if Shown_Track /= Drive_Track then
         Show_Track (Drive_Track);
      end if;
      S.Mode := (if Track.Is_Stage then Session.Stage
                 elsif Combo_Mode.Get_Active = 0 then Session.Hotlap else Session.Race);
      if In_Season then
         S.Mode := Session.Race;
      end if;
      if Combo_Mode.Get_Active = 0 and then Drive_Track = Chosen_Track then
         S.Practice := Integer'Max (0, Integer (Combo_Section.Get_Active));
      end if;
      if Env ("ADARACE_SECTION") /= "" then
         S.Practice := Natural'Value (Env ("ADARACE_SECTION"));
      end if;
      S.Two_Players := Two_Players and then not Track.Is_Stage;
      S.Online := (Hosting or else Joining_Mode) and then not Track.Is_Stage;
      if S.Online then
         S.Mode := Session.Race;
         Session.Online_Ready := False;
      end if;
      if S.Two_Players then
         S.Mode := Session.Race;   --  (the second player counts as one of the cars)
      end if;
      S.Kind := Chosen_Car;
      S.Opponents := Natural (Combo_Opp.Get_Active) + 1;
      S.Laps := (case Integer (Combo_Laps.Get_Active) is
                    when 0 => 3, when 1 => 5, when 2 => 10, when 3 => 20, when others => 999);
      --  Endurance: against the clock, from the golden hour into the night
      S.Minutes := (if Combo_Laps.Get_Active = 4 then 45 else 0);
      if Env ("ADARACE_MINUTES") /= "" then
         S.Minutes := Natural'Value (Env ("ADARACE_MINUTES"));
      end if;
      if S.Online then
         S.Opponents := 1;
         --  The host's race, whatever this menu says
         if Joining_Mode and then Join_Laps > 0 then
            S.Laps := Join_Laps;
            S.Minutes := Join_Minutes;
         end if;
      end if;
      S.Assist.Mode := Vehicle.Gearbox_Mode'Val (Integer (Combo_Gear.Get_Active));
      --  An H-shifter needs the wheel's lever, and a motorcycle's box is
      --  sequential: otherwise it would sit in neutral
      if S.Assist.Mode in Vehicle.H_Auto_Clutch | Vehicle.H_Clutch
        and then (Vehicle.Is_Bike (S.Kind) or else not Sim_Loop.Wheel_Present)
      then
         S.Assist.Mode := Vehicle.Paddles;
      end if;
      S.Assist.Abs_On := Combo_Abs.Get_Active = 0;
      S.Assist.Tc_On := Combo_Tc.Get_Active = 0;
      S.Assist.Wear_Rate := (case Integer (Combo_Wear.Get_Active) is
                                when 0 => 0.0, when 1 => 1.0, when others => 3.0);
      S.Assist.Fuel_Use := Combo_Wear.Get_Active > 0;
      S.Assist.Damage := (case Integer (Combo_Damage.Get_Active) is
                             when 0 => 0.0, when 1 => 0.5, when others => 1.0);
      S.Tune := Chosen_Setup;
      if In_Career then
         S.Kind := Career.Kind (Career.Reached);
         S.Laps := Career.Race_Laps;
         S.Minutes := 0;
         S.Tune := (others => <>);
         if S.Assist.Mode in Vehicle.H_Auto_Clutch | Vehicle.H_Clutch
           and then (Vehicle.Is_Bike (S.Kind) or else not Sim_Loop.Wheel_Present)
         then
            S.Assist.Mode := Vehicle.Paddles;
         end if;
      end if;
      S.Weather := Session.Weather_Kind'Val (Integer (Combo_Weather.Get_Active));
      S.Season := Session.Season_Kind'Val (Integer (Combo_Season.Get_Active));
      S.AI_Skill := (case Integer (Combo_Skill.Get_Active) is
                        when 0 => 0.80, when 1 => 0.87, when 2 => 0.93, when others => 0.98);
      if In_School then
         S := School.Prepare (Lesson_Chosen, S);
      end if;
      if Env ("ADARACE_LAPS") /= "" then
         S.Laps := Positive'Value (Env ("ADARACE_LAPS"));
      end if;
      Session.Start (S);
      if In_Rally then
         Rally.Carry_Over (Session.Cars (1));
      end if;
      School.Begin_Lesson (if In_School then Lesson_Chosen else 0);
      Codriver.Reset;
      Area.Make_Current;
      Scenery.Build_Guide;
      Options.Guide := In_School or else Combo_Aid.Get_Active > 0;
      Hud.Coach_On := In_School or else Combo_Aid.Get_Active = 2;
      Options.Ghost := not In_School;
      Apply_Time;
      Options.Fov := Float (Fov_Scale.Get_Value);
      Options.Look := 0.0;
      Sim_Loop.Set_FFB (Float (FFB_Scale.Get_Value) / 100.0);
      Sim_Loop.Pause (False);
      Sim_Loop.Resume;
      In_Menu := False;
      Menu.Hide;
      Setup_Box.Hide;
      Pause_Box.Hide;
      Last_Lights := 0;
      Was_Out := Session.Lights_Out;
      Window.Grab_Focus;
      Area.Grab_Focus;
      Say ((if In_Season
            then (if In_Career then "Career: " & Career.Series (Career.Reached) else "Championship")
                 & ", round" & Championship.Round_Number'Image & " of"
                 & Championship.Round_Total'Image & "  -  "
            else "")
           & (if Session.Config.Practice > 0
              then "Section " & Sections.Label (Session.Config.Practice) & "  -  " else "")
           & Track.Name (Drive_Track) & "  -  " & Vehicle.Name (S.Kind),
           (if In_Season then 5.0 else 3.0));
   end Begin_Drive;

   --  DRIVE in the menu: an online race goes by way of the network
   procedure Begin_From_Menu is
   begin
      if Hosting then
         Begin_Online;
         Begin_Drive;
      elsif Joining_Mode then
         Join_Track := 0;
         Begin_Online;
      else
         Net.Close;
         Begin_Drive;
      end if;
   end Begin_From_Menu;

   procedure To_Menu is
   begin
      Net.Close;
      Joining := False;
      Join_Track := 0;
      In_Menu := True;
      Pause_Box.Hide;
      Menu.Show;
      Setup_Box.Show;
      Start_Demo;
      Start_Button.Grab_Focus;
   end To_Menu;

   --  Watching it again: the race stands still meanwhile
   Camera_Before : Renderer.Camera_Kind := Renderer.Cockpit;
   Paused_Before : Boolean := False;

   procedure Toggle_Replay is
   begin
      if In_Menu then
         return;
      end if;
      if Replay.Active then
         Replay.Stop;
         Options.Camera := Camera_Before;
         if not Paused_Before then
            Sim_Loop.Pause (False);
         end if;
      elsif Replay.Length > 1.0 then
         Paused_Before := Sim_Loop.Paused;
         Sim_Loop.Pause (True);
         Pause_Box.Hide;
         Camera_Before := Options.Camera;
         Options.Camera := Renderer.Trackside;
         Replay.Start;
      end if;
   end Toggle_Replay;

   procedure Toggle_Pause is
   begin
      if In_Menu then
         return;
      end if;
      if Sim_Loop.Paused then
         Sim_Loop.Pause (False);
         Pause_Box.Hide;
      else
         Sim_Loop.Pause (True);
         Pause_Box.Show;
      end if;
   end Toggle_Pause;

   --  The button stays latched, so a second press must bring the view back
   procedure Toggle_Look_Back is
   begin
      if Options.Look = 0.0 then
         Options.Look := Ada.Numerics.Pi * 0.97;
         Say ("Looking back: same button for the front", 2.0);
      else
         Options.Look := 0.0;
      end if;
   end Toggle_Look_Back;

   --  At the end of a stage of a rally: on to the next, or home after the last
   procedure Advance_Rally is
   begin
      if Championship.Active and then Championship.Finished_Round then
         if Championship.Is_Last then
            Championship.Active := False;
            To_Menu;
         else
            Championship.Next_Round;
            Begin_Drive;
         end if;
      elsif Rally.Active and then Rally.Finished_Stage then
         if Rally.Is_Last then
            Rally.Active := False;
            To_Menu;
         else
            Rally.Next_Stage;
            Begin_Drive;
         end if;
      end if;
   end Advance_Rally;

   procedure Next_Camera is
      use Renderer;
   begin
      Options.Look := 0.0;
      Options.Camera :=
        (if Options.Camera = Camera_Kind'Last then Camera_Kind'First
         else Camera_Kind'Succ (Options.Camera));
      Say ((case Options.Camera is
               when Cockpit => "Cockpit",
               when Hood => "Hood",
               when Chase => "Chase",
               when Chase_Far => "Chase, far",
               when Trackside => "Trackside"), 1.0);
   end Next_Camera;

   --  Back in time.  Not where others count on the result
   Last_Rewind : Long_Float := -10.0;

   procedure Go_Back is
   begin
      if Championship.Active or else Rally.Active then
         Say ("No going back in a " & (if Rally.Active then "rally" else "championship"), 2.0);
      elsif not Session.Can_Rewind then
         Say ((if Session.Config.No_Records then "No going back in a lesson: F5 in pause tries again"
               elsif Session.Config.Online or else Session.Config.Two_Players
               then "No going back with two players"
               else "Nothing to go back to"), 2.0);
      elsif Sim_Loop.Now - Last_Rewind > 0.4 then
         Last_Rewind := Sim_Loop.Now;
         Sim_Loop.Rewind;
         Say ("Ten seconds back. This one does not count.", 2.5);
      end if;
   end Go_Back;

   procedure Change_FFB (By : Float) is
   begin
      FFB_Scale.Set_Value (FFB_Scale.Get_Value + Gdouble (By));
      Sim_Loop.Set_FFB (Float (FFB_Scale.Get_Value) / 100.0);
      Say ("Force feedback" & Integer'Image (Integer (FFB_Scale.Get_Value)) & " %", 1.0);
   end Change_FFB;

   ---------------------------------------------------------------------------
   --  Keys
   ---------------------------------------------------------------------------

   --  What a key or a button was chosen to do, once each press
   procedure Act (A : Controls.Action) is
      use Controls;
   begin
      case A is
         when Shift_Up => Sim_Loop.Request_Shift (True);
         when Shift_Down => Sim_Loop.Request_Shift (False);
         when Rewind => Go_Back;
         when Reset => Sim_Loop.Reset_Car;
         when Camera => Next_Camera;
         when Look_Back => Toggle_Look_Back;
         when Mirror => Options.Mirror := not Options.Mirror;
         when Ghost => Options.Ghost := not Options.Ghost;
         when Panels => Show_Panels := not Show_Panels;
         when Driving_Line =>
            Options.Guide := not Options.Guide;
            Say ((if Options.Guide then "Driving line on" else "Driving line off"), 1.5);
         when Voice =>
            Voice_On := not Voice_On;
            Say ((if Voice_On then "Co-driver speaks" else "Co-driver silent"), 1.5);
         when Mark => Mark_Moment;
         when others => null;
      end case;
   end Act;

   --  Those that count for as long as they are held.  Whether it was one
   function Hold_Key (A : Controls.Action; Down : Boolean) return Boolean is
      use Controls;
   begin
      case A is
         when Steer_Left => Keys.Left := Down;
         when Steer_Right => Keys.Right := Down;
         when Throttle => Keys.Throttle := Down;
         when Brake => Keys.Brake := Down;
         when Handbrake => Keys.Handbrake := Down;
         when Reverse_Gear => Sim_Loop.Request_Reverse (Down);
         when Look_Left => Options.Look := (if Down then -1.2 else 0.0);
         when Look_Right => Options.Look := (if Down then 1.2 else 0.0);
         when Look_Back => Options.Look := (if Down then Ada.Numerics.Pi * 0.97 else 0.0);
         when others => return False;
      end case;
      return True;
   end Hold_Key;

   Back_Held : Boolean := False;   --  the rewind key, which repeats by itself

   function Key_Press (Self : access Gtk.Widget.Gtk_Widget_Record'Class;
                       Event : Gdk.Event.Gdk_Event_Key) return Boolean
   is
      pragma Unreferenced (Self);
      use Gdk.Types.Keysyms;
      K : constant Gdk.Types.Gdk_Key_Type := Event.Keyval;
   begin
      if K = GDK_F11 then
         Is_Fullscreen := not Is_Fullscreen;
         if Is_Fullscreen then
            Window.Fullscreen;
         else
            Window.Unfullscreen;
         end if;
         return True;
      end if;
      if Controls_Panel.Is_Open then
         if Controls_Panel.Waiting or else K = GDK_Escape then
            Controls_Panel.Take_Key (Natural (K));
            return True;
         end if;
         return False;
      elsif Records_Panel.Is_Open then
         if K = GDK_Escape then
            Records_Panel.Close;
            return True;
         end if;
         return False;
      end if;
      if In_Menu then
         if K = GDK_Return or else K = GDK_KP_Enter then
            Begin_From_Menu;
            return True;
         elsif K = GDK_Escape then
            Gtk.Main.Main_Quit;
            return True;
         end if;
         return False;
      end if;
      --  The replay's own keys while it runs
      if Replay.Active then
         if K = GDK_F2 or else K = GDK_Escape then Toggle_Replay;
         elsif K = GDK_Left then Replay.Seek (-5.0);
         elsif K = GDK_Right then Replay.Seek (5.0);
         elsif K = GDK_Up then Replay.Speed := Float'Min (4.0, (if Replay.Speed = 0.0 then 0.25 else Replay.Speed * 2.0));
         elsif K = GDK_Down then Replay.Speed := (if Replay.Speed <= 0.25 then 0.0 else Replay.Speed / 2.0);
         elsif K = GDK_space then Replay.Speed := (if Replay.Speed = 0.0 then 1.0 else 0.0);
         elsif K = GDK_LC_c then Next_Camera;
         end if;
         return True;
      end if;
      if K = GDK_F2 then
         Toggle_Replay;
         return True;
      end if;
      --  Two players without a wheel: the second drives on W A S D
      if Session.Config.Two_Players and then not Sim_Loop.Wheel_Present
        and then (K = GDK_LC_w or else K = GDK_LC_a or else K = GDK_LC_s or else K = GDK_LC_d)
      then
         if K = GDK_LC_w then Keys.Throttle_2 := True;
         elsif K = GDK_LC_s then Keys.Brake_2 := True;
         elsif K = GDK_LC_a then Keys.Left_2 := True;
         else Keys.Right_2 := True;
         end if;
         Sim_Loop.Set_Keys (Keys);
         return True;
      end if;
      declare
         A : Controls.Action;
         Found : Boolean;
         use type Controls.Action;
      begin
         Controls.Find_Key (Natural (K), A, Found);
         if Found then
            if not Hold_Key (A, Down => True)
              and then not (A = Controls.Rewind and then Back_Held)
            then
               Act (A);
            end if;
            Back_Held := Back_Held or else A = Controls.Rewind;
            Sim_Loop.Set_Keys (Keys);
            return True;
         end if;
      end;
      if K = GDK_Return then
         Advance_Rally;
      elsif K = GDK_F9 then
         Want_Record := True;
      elsif K = GDK_plus or else K = GDK_KP_Add then Change_FFB (5.0);
      elsif K = GDK_minus or else K = GDK_KP_Subtract then Change_FFB (-5.0);
      elsif K = GDK_bracketright then Options.Fov := Float'Min (90.0, Options.Fov + 2.0);
      elsif K = GDK_bracketleft then Options.Fov := Float'Max (30.0, Options.Fov - 2.0);
      elsif K = GDK_Escape or else K = GDK_LC_p then Toggle_Pause;
      elsif K = GDK_F5 and then Sim_Loop.Paused then
         Sim_Loop.Restart;
         Toggle_Pause;
      elsif K = GDK_F10 and then Sim_Loop.Paused then
         To_Menu;
      else
         return False;
      end if;
      Sim_Loop.Set_Keys (Keys);
      return True;
   end Key_Press;

   function Key_Release (Self : access Gtk.Widget.Gtk_Widget_Record'Class;
                         Event : Gdk.Event.Gdk_Event_Key) return Boolean
   is
      pragma Unreferenced (Self);
      use Gdk.Types.Keysyms;
      K : constant Gdk.Types.Gdk_Key_Type := Event.Keyval;
   begin
      if K = GDK_LC_w then Keys.Throttle_2 := False;
      elsif K = GDK_LC_s then Keys.Brake_2 := False;
      elsif K = GDK_LC_a then Keys.Left_2 := False;
      elsif K = GDK_LC_d then Keys.Right_2 := False;
      end if;
      declare
         A : Controls.Action;
         Found : Boolean;
         use type Controls.Action;
      begin
         Controls.Find_Key (Natural (K), A, Found);
         if Found and then A = Controls.Rewind then
            Back_Held := False;
         end if;
         if not Found or else not Hold_Key (A, Down => False) then
            return False;
         end if;
      end;
      Sim_Loop.Set_Keys (Keys);
      return True;
   end Key_Release;

   --  The panels over the menu ------------------------------------------------

   procedure Back_To_Menu is
   begin
      Save_Choices;
      Menu.Show;
      Setup_Box.Show;
      Start_Button.Grab_Focus;
   end Back_To_Menu;

   procedure Open_Records is
   begin
      Menu.Hide;
      Setup_Box.Hide;
      Records_Panel.Open;
   end Open_Records;

   procedure Open_Controls is
   begin
      Menu.Hide;
      Setup_Box.Hide;
      Controls_Panel.Open;
   end Open_Controls;

   --  Wheel buttons -----------------------------------------------------------

   procedure Wheel_Buttons is
      use Wheel;
      B : Button;
   begin
      while Sim_Loop.Next_Button (B) loop
         if Controls_Panel.Is_Open then
            Controls_Panel.Take_Button (B);
         elsif Records_Panel.Is_Open then
            if B = Circle then
               Records_Panel.Close;
            end if;
         elsif In_Menu then
            case B is
               when Pad_Up => Move_Row (-1);
               when Pad_Down => Move_Row (1);
               when Pad_Left => Change_Row (-1);
               when Pad_Right => Change_Row (1);
               when Cross | Enter =>
                  Begin_From_Menu;
               when Triangle => Open_Records;
               when others => null;
            end case;
         elsif Replay.Active then
            case B is
               when Wheel.Options | Cross | Circle => Toggle_Replay;
               when Pad_Left => Replay.Seek (-5.0);
               when Pad_Right => Replay.Seek (5.0);
               when Triangle => Next_Camera;
               when others => null;
            end case;
         elsif Sim_Loop.Paused then
            case B is
               when Triangle => Toggle_Replay;
               when Wheel.Options | Cross => Toggle_Pause;
               when Square =>
                  Sim_Loop.Restart;
                  Toggle_Pause;
               when Circle => To_Menu;
               when others => null;
            end case;
         else
            case B is
               when Cross | Enter =>
                  Advance_Rally;
               when Wheel.Options => Toggle_Pause;
               when Plus | Dial_Right => Change_FFB (5.0);
               when Minus | Dial_Left => Change_FFB (-5.0);
               when others =>
                  declare
                     A : Controls.Action;
                     Found : Boolean;
                  begin
                     Controls.Find_Button (B, A, Found);
                     if Found then
                        Act (A);
                     end if;
                  end;
            end case;
         end if;
      end loop;
   end Wheel_Buttons;

   ---------------------------------------------------------------------------
   --  Rendering
   ---------------------------------------------------------------------------

   procedure Realize (Widget, Data : System.Address) with Convention => C;
   procedure Realize (Widget, Data : System.Address) is
      pragma Unreferenced (Widget, Data);
   begin
      Area.Make_Current;
      if Area.Error_Message /= "" then
         Ada.Text_IO.Put_Line ("OpenGL 4.5 is needed: " & Area.Error_Message);
         return;
      end if;
      Renderer.Create;
      Hud_Layer.Create;
      Car_Model.Build;
      Ready := True;
      Sim_Loop.Boot (Env ("ADARACE_NOWHEEL") = "");
      Start_Demo;
      Audio.Start;
      if Env ("ADARACE_AUTOSTART") /= "" then
         Begin_From_Menu;
         if Env ("ADARACE_AUTOPILOT") /= "" then
            --  (for the automated checks) the AI drives, under the player's rules
            Sim_Loop.Halt;
            Session.Force_AI := True;
            Session.Stunt_Riders := Env ("ADARACE_STUNT") /= "";
            if Env ("ADARACE_FALL_AT") /= "" then
               Session.Fall_At := Float'Value (Env ("ADARACE_FALL_AT"));
            end if;
            Sim_Loop.Resume;
         end if;
         if Env ("ADARACE_DEMO_CAM") /= "" then
            --  (for the automated checks) the AI drives the car in the picture
            Sim_Loop.Halt;
            Session.Config.Mode := Session.Demo;
            Sim_Loop.Resume;
         end if;
      end if;
   exception
      when E : others =>
         Ada.Text_IO.Put_Line ("Start failed: " & Ada.Exceptions.Exception_Information (E));
         Gtk.Main.Main_Quit;
   end Realize;

   procedure Update_Sound (F : Sim_Loop.Frame) is
      P : Audio.Params;
      Sq : Float := 0.0;
   begin
      for W in Vehicle.Wheel_Id loop
         Sq := Float'Max (Sq, F.Slides (W));
      end loop;
      P.Rpm := F.Rpm;
      P.Load := F.Load;
      P.Speed := F.Speed;
      P.Squeal := Float'Min (1.0, Sq * 1.6);
      P.Rumble := (if F.On_Kerb then Float'Min (1.0, F.Speed / 10.0) else 0.0);
      P.Dirt := (if F.Off_Road then 1.0
                 elsif F.On_Dirt then Float'Min (0.7, F.Speed / 25.0) else 0.0);
      P.Scrape := F.Scrape;
      P.Inside := Renderer.Listener_Inside (Options);
      P.Engine := (case Session.Config.Kind is
                      when Vehicle.Road_GT => Audio.V8,
                      when Vehicle.Race_GT3 => Audio.V10,
                      when Vehicle.Rally_4WD => Audio.Turbo_Four,
                      when Vehicle.Classic_RWD => Audio.Old_Four,
                      when Vehicle.Hyper_AWD => Audio.V10,
                      when Vehicle.Sport_Bike => Audio.Bike_Four);
      P.Rain := Track.Wet * (if Session.Config.Weather = Session.Rain then 1.0 else 0.0);
      P.Snowy := Track.Snow > 0.5;
      P.Wipers := Session.Config.Weather in Session.Rain | Session.Snowing;
      P.Master := (if In_Menu or else Sim_Loop.Paused then Volume * 0.15 else Volume);
      --  The nearest others
      for I in 2 .. Natural'Min (F.Count, 5) loop
         declare
            L, Pan : Float;
         begin
            Renderer.Hearing (F.Poses (I), L, Pan);
            P.Others_V (I - 1) := (Rpm => F.Poses (I).Rpm, Level => L, Pan => Pan);
         end;
      end loop;
      Audio.Set (P);

      --  The co-driver reads the road ahead (not again in a replay)
      if Session.Config.Mode = Session.Stage and then Voice_On and then not Replay.Active then
         if not F.Laps (1).On_Grid and then not F.Laps (1).Finished then
            Codriver.Update (F.Laps (1).S, F.Speed, Track.Stage_End - F.Laps (1).Progress);
            declare
               W : Codriver.Word;
               Got : Boolean;
            begin
               loop
                  Codriver.Next_Word (W, Got);
                  exit when not Got;
                  Audio.Speak (W);
               end loop;
            end;
         end if;
      end if;

      if F.Gear /= Last_Gear then
         Audio.Clunk;
         Last_Gear := F.Gear;
      end if;
      if F.Impact > 2.0 and then F.Impact > Last_Impact + 0.5 then
         Audio.Thud (Float'Min (1.0, F.Impact / 14.0));
      end if;
      Last_Impact := F.Impact;
      if F.Lights /= Last_Lights and then F.Lights > Last_Lights then
         Audio.Beep (False);
      end if;
      Last_Lights := F.Lights;
      if F.Lights_Out and then not Was_Out then
         Audio.Beep (True);
      end if;
      Was_Out := F.Lights_Out;
   end Update_Sound;

   procedure Write_Picture (W, H : Natural) is
      use Ada.Text_IO;
      use Interfaces.C;
      type Bytes is array (Natural range <>) of aliased unsigned_char;
      type Bytes_Access is access Bytes;
      Data : constant Bytes_Access := new Bytes (0 .. W * H * 4 - 1);
      Name : constant String := To_String (Shot_File);
   begin
      GL.glReadPixels (0, 0, GL.GLsizei (W), GL.GLsizei (H), GL.GL_RGBA, GL.GL_UNSIGNED_BYTE,
                       Data (0)'Address);
      declare
         F : File_Type;
      begin
         Create (F, Out_File, Name);
         Put (F, "P6" & W'Image & H'Image & " 255" & ASCII.LF);
         for Row in reverse 0 .. H - 1 loop
            declare
               Line : String (1 .. W * 3);
            begin
               for X in 0 .. W - 1 loop
                  for C in 0 .. 2 loop
                     Line (X * 3 + C + 1) :=
                       Character'Val (Integer (Data (Row * W * 4 + X * 4 + C)));
                  end loop;
               end loop;
               Put (F, Line);
            end;
         end loop;
         Close (F);
      end;
   end Write_Picture;

   function Render (A, Context, Data : System.Address) return Gboolean
     with Convention => C;
   function Render (A, Context, Data : System.Address) return Gboolean is
      pragma Unreferenced (A, Context, Data);
      Prev, Cur : Sim_Loop.Frame;
      Viewport : aliased GL.GLint_Array (0 .. 3) := (others => 0);
      Now_T : constant Long_Float := Sim_Loop.Now;
      Dt : constant Float := Float'Min (0.1, Float (Now_T - Last_Frame_T));
   begin
      if not Ready or else Shown_Track = 0 then
         return 1;
      end if;
      Last_Frame_T := Now_T;
      if Dt > 0.0 then
         Fps_Smooth := Fps_Smooth + (1.0 / Dt - Fps_Smooth) * 0.05;
         if Frame_Count >= 60 then
            Late_20 := Late_20 + (if Dt > 0.020 then 1 else 0);
            Late_34 := Late_34 + (if Dt > 0.034 then 1 else 0);
            Worst_Frame := Float'Max (Worst_Frame, Dt);
         end if;
      end if;
      Sim_Loop.Latest (Prev, Cur);
      if Replay.Active then
         Replay.Advance (Dt);
         Replay.Pair (Now_T, Prev, Cur);
      elsif not In_Menu and then not Sim_Loop.Paused then
         Replay.Keep (Cur);
      end if;
      GL.glGetIntegerv (GL.GL_VIEWPORT, Viewport (0)'Address);
      declare
         W : constant Natural := Natural (Viewport (2));
         H : constant Natural := Natural (Viewport (3));
         Opt : Renderer.View_Options := Options;
         Msg : constant String :=
           (if Replay.Active
            then "REPLAY" & (if Replay.Speed = 0.0 then "  stopped"
                             elsif Replay.Speed = 1.0 then ""
                             else " " & Natural'Image (Natural (Replay.Speed * 100.0)) & " %")
                 & "   <- -> 5 s   up/down speed   space stop   C camera   F2 back"
            elsif Now_T < Message_Until then To_String (Message) else "");
      begin
         Opt.Dt := Dt;
         Opt.Fade := 0.0;
         if not In_Menu and then Session.Config.Mode = Session.Race
           and then Session.Config.Minutes > 0
         then
            --  Endurance: the golden hour, dusk at a third, night by two thirds
            declare
               Whole : constant Float := Float (Session.Config.Minutes) * 60.0;
               P : constant Float := Float'Min (1.0, (Whole - Session.Time_Left) / Whole);
            begin
               if P < 0.33 then
                  Opt.Day := Renderer.Golden_Hour;
                  Opt.Day_Next := Renderer.Dusk;
                  Opt.Fade := P / 0.33;
               elsif P < 0.66 then
                  Opt.Day := Renderer.Dusk;
                  Opt.Day_Next := Renderer.Night;
                  Opt.Fade := (P - 0.33) / 0.33;
               else
                  Opt.Day := Renderer.Night;
               end if;
            end;
         end if;
         if In_Menu then
            Opt.Camera := Renderer.Trackside;
            Opt.Mirror := False;
            Opt.Guide := False;
            Opt.Day := Renderer.Time_Of_Day'Val (Integer (Combo_Time.Get_Active));
         end if;
         declare
            T0 : constant Long_Float := Sim_Loop.Now;
            Halves : constant Boolean :=
              not In_Menu and then Session.Config.Two_Players and then Cur.Count >= 2;
         begin
            Hud.Split := Halves;
            if Halves then
               --  Player one above, player two below
               Renderer.Draw (Prev, Cur, Opt, W, H / 2, Focus => 1, Y0 => H - H / 2);
               Renderer.Draw (Prev, Cur, Opt, W, H / 2, Focus => 2, Y0 => 0);
               --  (back to the whole window, which the next frame reads its size from)
               GL.glViewport (0, 0, GL.GLsizei (W), GL.GLsizei (H));
            else
               Renderer.Draw (Prev, Cur, Opt, W, H);
            end if;
            Time_Scene := Time_Scene + (Sim_Loop.Now - T0);
         end;
         Hud.In_Cockpit := Options.Camera = Renderer.Cockpit;
         if not In_Menu then
            Hud.Draw (Cur, W, H, Msg, (if Env ("ADARACE_FPS") /= "" then Fps_Smooth else 0.0), Show_Panels);
         end if;
         if Profile then
            GL.glFinish.all;
         end if;
         Time_All := Time_All + (Sim_Loop.Now - Now_T);
         if Want_Record then
            Want_Record := False;
            if Recorder.Active then
               Recorder.Stop;
            else
               Recorder.Start (W, H);
            end if;
            Say (Recorder.Message, 4.0);
         end if;
         --  ADARACE_RECORD: start some way into the drive, then leave
         if Record_For > 0.0 then
            if not Recorder.Active and then Float (Now_T) >= Record_At then
               Recorder.Start (W, H);
            elsif Recorder.Active and then Float (Recorder.Seconds) >= Record_For then
               Recorder.Stop;
               Record_For := 0.0;
               Gtk.Main.Main_Quit;
            end if;
         end if;
         --  (for the automated checks) a replay started by itself
         if Replay_From > 0 and then Frame_Count = Replay_From then
            Toggle_Replay;
         end if;
         Recorder.Frame (W, H);
         Update_Sound (Cur);
         Frame_Count := Frame_Count + 1;
         if Frame_Count = 60 then
            Started_At := Now_T;
         end if;
         if Shot_Frame > 0 and then Frame_Count = Shot_Frame then
            Write_Picture (W, H);
            Ada.Text_IO.Put_Line ("average fps"
                                  & Integer'Image (Integer (Long_Float (Frame_Count - 60) / (Now_T - Started_At)))
                                  & "  fps" & Integer'Image (Integer (Fps_Smooth))
                                  & "  over20ms" & Late_20'Image & "  over34ms" & Late_34'Image
                                  & "  worst ms" & Integer'Image (Integer (Worst_Frame * 1000.0))
                                  & "  physics load"
                                  & Integer'Image (Integer (Sim_Loop.Physics_Load * 100.0)) & " %"
                                  & "  scene ms" & Integer'Image (Integer (Time_Scene / Long_Float (Frame_Count) * 1000.0))
                                  & "  sound peak" & Audio.Peak'Image
                                  & "  frame ms" & Integer'Image (Integer (Time_All / Long_Float (Frame_Count) * 1000.0)));
            Gtk.Main.Main_Quit;
         end if;
      end;
      return 1;
   exception
      when E : others =>
         Ada.Text_IO.Put_Line ("Frame failed: " & Ada.Exceptions.Exception_Information (E));
         Gtk.Main.Main_Quit;
         return 1;
   end Render;

   --  ADARACE_SELFTEST: through the screens by itself, as a person would
   Self_Test : Boolean := False;
   Test_Tick : Natural := 0;

   Test_Time : Float := 0.0;
   Test_Could : Boolean := False;

   procedure Test_Step is
   begin
      Test_Tick := Test_Tick + 1;
      case Test_Tick is
         when 120 => Toggle_Pause;
         when 200 => Toggle_Pause;
         when 260 =>
            Toggle_Pause;
            Sim_Loop.Restart;
         when 300 => Toggle_Pause;
         when 360 =>
            Toggle_Pause;
            To_Menu;
         when 480 => Combo_Track.Set_Active ((Combo_Track.Get_Active + 1) mod Gint (Track.Track_Count));
         when 600 => Combo_Car.Set_Active ((Combo_Car.Get_Active + 1) mod 2);
         when 640 => Combo_Weather.Set_Active (1);
         when 680 => Combo_Season.Set_Active (2);
         when 720 => Begin_Drive;
         when 780 =>
            Toggle_Look_Back;
            if Options.Look = 0.0 then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: the look back button did nothing");
            end if;
         when 800 =>
            Toggle_Look_Back;
            if Options.Look /= 0.0 then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: the look back button is stuck");
            end if;
         when 820 => Toggle_Look_Back;
         when 850 =>
            Toggle_Replay;
            if not Replay.Active then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: no replay to watch");
            end if;
         when 880 =>
            if Replay.Position <= 0.0 then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: the replay did not move");
            end if;
            Toggle_Replay;
            if Replay.Active or else Sim_Loop.Paused then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: the replay did not end cleanly");
            end if;
         when 840 =>
            Next_Camera;
            if Options.Look /= 0.0 then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: a new camera still looks back");
            end if;
         when 900 => Sim_Loop.Reset_Car;
         when 940 =>
            Test_Time := Session.Time;
            Test_Could := Session.Can_Rewind;   --  (not on a stage under its lights)
            Act (Controls.Rewind);
         when 960 =>
            if Test_Could /= (Session.Time < Test_Time - 1.0)
              or else Test_Could /= Session.Laps (1).Invalid
            then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: going back in time");
            end if;
         when 970 =>
            To_Menu;
            Open_Records;
         when 975 =>
            Records_Panel.Close;
            Open_Controls;
         when 980 =>
            Controls_Panel.Close;
            if Records_Panel.Is_Open or else Controls_Panel.Is_Open or else not Menu.Get_Visible then
               Ada.Text_IO.Put_Line ("SELF TEST FAILED: the panels do not close");
            end if;
         when 1000 =>
            Ada.Text_IO.Put_Line ("self test done on " & Track.Name (Track.Loaded));
            Gtk.Main.Main_Quit;
         when others => null;
      end case;
   end Test_Step;

   function Tick (Widget : not null access Gtk.Widget.Gtk_Widget_Record'Class;
                  Frame_Clock : not null access Gdk.Frame_Clock.Gdk_Frame_Clock_Record'Class)
                  return Boolean
   is
      pragma Unreferenced (Widget, Frame_Clock);
   begin
      Wheel_Buttons;
      --  Joining: say hello until the host gives the race, then drive it
      if Joining then
         Join_Wait := Join_Wait + 1;
         if Join_Wait mod 30 = 0 then
            Net.Send_Hello;
         end if;
         declare
            R : Net.Race_Word;
         begin
            if Net.Go_Received (R) then
               Joining := False;
               Join_Track := Track.With_Key (R.Road (1 .. R.Road_Len));
               if Join_Track = 0 then
                  Net.Close;
                  Status.Set_Text ("The host's road, " & R.Road (1 .. R.Road_Len)
                                   & ", is not in this machine's tracks folder");
               else
                  Join_Laps := R.Laps;
                  Join_Minutes := R.Minutes;
                  Begin_Drive;
               end if;
            end if;
         end;
      end if;
      --  A stage of a rally finished: its times go on the table
      if Rally.Active and then not In_Menu and then not Rally.Finished_Stage then
         declare
            Prev, Cur : Sim_Loop.Frame;
         begin
            Sim_Loop.Latest (Prev, Cur);
            if Cur.Laps (1).Finished then
               Rally.Finish_Stage (Cur.Laps (1).Finish_Time, Session.Cars (1));
            end if;
         end;
      end if;
      --  A round of the season run: its points go on the table
      if Championship.Active and then not In_Menu and then not Championship.Finished_Round then
         declare
            Prev, Cur : Sim_Loop.Frame;
         begin
            Sim_Loop.Latest (Prev, Cur);
            if Cur.Race_Over then
               Championship.Finish_Round;
               if In_Career and then Championship.Is_Last then
                  declare
                     T : constant Career.Tier := Career.Reached;
                     Table : constant Championship.Table := Championship.Standings;
                     Place : Positive := Table'Last;
                     Opened : Boolean;
                  begin
                     for K in Table'Range loop
                        if Table (K).Car = 1 then
                           Place := K - Table'First + 1;
                        end if;
                     end loop;
                     Career.Season_Over (T, Place, Opened);
                     Say (Career.Series (T) & ": " & Ordinal (Place) & " overall.  "
                          & (if Opened then "Next: the " & Career.Series (Career.Reached) & " is open!"
                             elsif Place <= 3 then "The whole career is won!"
                             else "A place in the top three opens the next series."),
                          10.0);
                  end;
               end if;
            end if;
         end;
      end if;
      --  (for the automated checks) a picture of the table when it comes up
      if Shot_At_Table and then Shot_Frame = 0
        and then ((Rally.Active and then Rally.Finished_Stage)
                  or else (Championship.Active and then Championship.Finished_Round))
      then
         Shot_Frame := Frame_Count + 40;
      end if;
      --  (for the automated checks) on to the next stage or round by itself
      if Rally_Auto
        and then ((Rally.Active and then Rally.Finished_Stage)
                  or else (Championship.Active and then Championship.Finished_Round))
      then
         Rally_Wait := Rally_Wait + 1;
         if Rally_Wait = 240 then
            Rally_Wait := 0;
            if Championship.Active and then Championship.Is_Last then
               Ada.Text_IO.Put_Line ("season done, behind the leader by"
                                     & Championship.Leader_Gap'Image & " points");
               Gtk.Main.Main_Quit;
            elsif Rally.Active and then Rally.Is_Last then
               Ada.Text_IO.Put_Line ("rally done, position" & Rally.Position'Image);
               Gtk.Main.Main_Quit;
            else
               Advance_Rally;
            end if;
         end if;
      end if;
      if Self_Test then
         Test_Step;
      end if;
      if In_Menu and then Sim_Loop.Wheel_Present /= Wheel_Shown then
         Wheel_Shown := Sim_Loop.Wheel_Present;
         Status.Set_Text ((if Wheel_Shown then "Racing wheel found"
                           else "No racing wheel: arrow keys"));
      end if;
      --  In the menu a new track or car shows behind it
      if In_Menu and then Ready then
         if Pending_Track /= 0 then
            Pending_Track := 0;
            Start_Demo;
         end if;
      end if;
      Area.Queue_Render;
      return True;
   end Tick;

   ---------------------------------------------------------------------------
   --  Building the window
   ---------------------------------------------------------------------------

   --  A new circuit, car or weather shows behind the menu
   procedure Changed_Choice is
   begin
      if Ready and then In_Menu then
         Pending_Track := 1;
      end if;
   end Changed_Choice;

   procedure On_Destroy (Self : access Gtk.Widget.Gtk_Widget_Record'Class) is
      pragma Unreferenced (Self);
   begin
      Gtk.Main.Main_Quit;
   end On_Destroy;

   procedure Build_Pause is
      T, L : Gtk.Label.Gtk_Label;
   begin
      Gtk.Box.Gtk_New_Vbox (Pause_Box, False, 12);
      Pause_Box.Set_Name ("pause");
      Pause_Box.Set_Halign (Gtk.Widget.Align_Center);
      Pause_Box.Set_Valign (Gtk.Widget.Align_Center);
      Gtk.Label.Gtk_New (T, "PAUSED");
      T.Set_Name ("pausetitle");
      Pause_Box.Pack_Start (T, False, False);
      Gtk.Label.Gtk_New
        (L, "Esc / Options: go on" & ASCII.LF
         & "F5 / Square: restart" & ASCII.LF
         & "F10 / Circle: back to the menu");
      Pause_Box.Pack_Start (L, False, False);
   end Build_Pause;

   procedure Find_Home is
      --  Shaders are found relative to the project
      Cmd : constant String := Ada.Command_Line.Command_Name;
   begin
      if not Ada.Directories.Exists ("shaders/world.vert") then
         for I in reverse Cmd'Range loop
            if Cmd (I) = '/' then
               Ada.Directories.Set_Directory (Cmd (Cmd'First .. I) & "..");
               exit;
            end if;
         end loop;
      end if;
   end Find_Home;

   procedure Run is
      Over : Gtk.Overlay.Gtk_Overlay;
      Id : Guint;
      Provider : Gtk.Css_Provider.Gtk_Css_Provider;
      Dummy : Boolean;
   begin
      Find_Home;
      Gtk.Main.Init;

      Gtk.Css_Provider.Gtk_New (Provider);
      Dummy := Provider.Load_From_Data (Css, null);
      Gtk.Style_Context.Add_Provider_For_Screen
        (Gdk.Screen.Get_Default, Gtk.Css_Provider."+" (Provider),
         Gtk.Style_Provider.Priority_Application);

      Gtk.Window.Gtk_New (Window);
      Window.Set_Title ("AdaRace");
      Window.Set_Default_Size (1600, 900);
      Window.On_Destroy (On_Destroy'Access);
      Window.On_Key_Press_Event (Key_Press'Access, False);
      Window.On_Key_Release_Event (Key_Release'Access, False);

      GL_Area.Gtk_New (Area);
      Area.Set_Required_Version (4, 5);
      Area.Set_Has_Depth_Buffer (False);
      Area.On_Realize (Realize'Access);
      Area.On_Render (Render'Access);
      Area.Set_Can_Focus (True);

      Gtk.Overlay.Gtk_New (Over);
      Main_Menu.Build
        ((Drive => Begin_From_Menu'Access, Changed => Changed_Choice'Access,
          Records => Open_Records'Access, Controls => Open_Controls'Access));
      Build_Pause;
      Over.Add (Area);
      Over.Add_Overlay (Menu);
      Over.Add_Overlay (Setup_Box);
      Over.Add_Overlay (Pause_Box);
      Records_Panel.Build (Over, Back_To_Menu'Access);
      Controls_Panel.Build (Over, Back_To_Menu'Access);
      Window.Add (Over);

      Load_Choices;
      if Env ("ADARACE_VOLUME") /= "" then
         Volume := Float'Value (Env ("ADARACE_VOLUME"));
      end if;
      Profile := Env ("ADARACE_PROFILE") /= "";
      Self_Test := Env ("ADARACE_SELFTEST") /= "";
      Shot_File := To_Unbounded_String (Env ("ADARACE_SHOT"));
      if Env ("ADARACE_SHOT_FRAME") /= "" then
         Shot_Frame := Natural'Value (Env ("ADARACE_SHOT_FRAME"));
      end if;
      if Env ("ADARACE_TRACK") /= "" then
         Combo_Track.Set_Active (Gint'Value (Env ("ADARACE_TRACK")) - 1);
      end if;
      if Env ("ADARACE_CAR") /= "" then
         Combo_Car.Set_Active (Gint'Value (Env ("ADARACE_CAR")));
      end if;
      if Env ("ADARACE_MODE") /= "" then
         Combo_Mode.Set_Active (Gint'Value (Env ("ADARACE_MODE")));
      end if;
      if Env ("ADARACE_TIME") /= "" then
         Combo_Time.Set_Active (Gint'Value (Env ("ADARACE_TIME")));
      end if;
      if Env ("ADARACE_RECORD_FOR") /= "" then
         Record_For := Float'Value (Env ("ADARACE_RECORD_FOR"));
         if Env ("ADARACE_RECORD_AT") /= "" then
            Record_At := Float'Value (Env ("ADARACE_RECORD_AT"));
         end if;
      end if;
      Rally_Auto := Env ("ADARACE_RALLY_AUTO") /= "";
      Shot_At_Table := Env ("ADARACE_SHOT_TABLE") /= "";
      if Env ("ADARACE_REPLAY_AT") /= "" then
         Replay_From := Natural'Value (Env ("ADARACE_REPLAY_AT"));
      end if;
      if Env ("ADARACE_JOIN") /= "" then
         Host_Entry.Set_Text (Env ("ADARACE_JOIN"));
      end if;
      if Env ("ADARACE_WEATHER") /= "" then
         Combo_Weather.Set_Active (Gint'Value (Env ("ADARACE_WEATHER")));
      end if;
      if Env ("ADARACE_SEASON") /= "" then
         Combo_Season.Set_Active (Gint'Value (Env ("ADARACE_SEASON")));
      end if;
      if Env ("ADARACE_AID") /= "" then
         Combo_Aid.Set_Active (Gint'Value (Env ("ADARACE_AID")));
      end if;
      if Env ("ADARACE_LESSON") /= "" then
         Combo_Lesson.Set_Active (Gint'Value (Env ("ADARACE_LESSON")));
      end if;
      if Env ("ADARACE_ORBIT") /= "" then
         Options.Orbit := Float'Value (Env ("ADARACE_ORBIT")) * Ada.Numerics.Pi / 180.0;
      end if;
      if Env ("ADARACE_CAMERA") /= "" then
         Options.Camera := Renderer.Camera_Kind'Value (Env ("ADARACE_CAMERA"));
      end if;

      Main_Menu.Setup_Follows_Car;

      Window.Show_All;
      --  GTK's handshake with the compositor settles into every other
      --  refresh here (40 fps); without it the frame clock keeps the display's
      if Env ("ADARACE_FRAME_SYNC") = "" then
         Set_Frame_Sync (Window.Get_Window, 0);
      end if;
      if Env ("ADARACE_FULLSCREEN") /= "" then
         Window.Fullscreen;
         Is_Fullscreen := True;
      end if;
      Pause_Box.Hide;
      Records_Panel.Hide_At_Start;
      Controls_Panel.Hide_At_Start;
      if Env ("ADARACE_PANEL") = "records" then
         Open_Records;   --  (for pictures)
      elsif Env ("ADARACE_PANEL") = "controls" then
         Open_Controls;
      end if;
      Start_Button.Grab_Focus;
      Id := Area.Add_Tick_Callback (Tick'Access);
      pragma Unreferenced (Id);
      Gtk.Main.Main;

      Recorder.Stop;
      Net.Close;
      Sim_Loop.Shutdown;
      Audio.Stop;
   end Run;

end App;
